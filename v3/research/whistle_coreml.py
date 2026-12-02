"""Convert the pinned, unlabelled Polish encoder to a local Core ML candidate.

Research only: never installs into the app, publishes weights, or emits learner
scores. Exact-length batch-one inputs; no hidden padding/truncation. First
prove traced graph shape parity, then compare converted numerical outputs on
original reference features and independent deterministic shape probes.
"""
import argparse
import json
from pathlib import Path
import subprocess
import tempfile
import time
import wave

from whistle_inference import load_encoder, REVISION, CAT_REVISION, WEIGHTS_SHA
from reference_smoke import select, PROMPTS, CONTRAST_PROMPTS


def register_view_as_lowering():
    # Core ML Tools 9 has no aten::view_as lowering. CAT uses it twice in
    # relative-position attention. Preserve runtime target shape, not the
    # dimensions of the example trace; do not change upstream source.
    from coremltools.converters.mil import Builder as mb
    from coremltools.converters.mil.frontend.torch.ops import _get_inputs
    from coremltools.converters.mil.frontend.torch.torch_op_registry import (
        _TORCH_OPS_REGISTRY, register_torch_op,
    )

    if "view_as" not in _TORCH_OPS_REGISTRY:
        @register_torch_op
        def view_as(context, node):
            x, target = _get_inputs(context, node, expected=2)
            result = mb.reshape(x=x, shape=mb.shape(x=target), name=node.name)
            context.add(result, node.name)


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--model-dir", type=Path, required=True)
    p.add_argument("--cat-source", type=Path, required=True)
    p.add_argument("--manifest", type=Path, required=True)
    p.add_argument("--output", type=Path, required=True)
    p.add_argument("--native-fixtures", type=Path,
                   help="Write original public PCM and PyTorch evidence to an ephemeral fixture")
    p.add_argument("--compression-study", action="store_true",
                   help="Measure candidate FP16 and INT8 packages without activating them")
    p.add_argument("--adapter-json", type=Path,
                   help="Combine a private fixed W23 adapter with the original encoder; local-only")
    args = p.parse_args()
    if args.adapter_json:
        if args.compression_study:
            p.error("Adapter candidate uses a separate compression acceptance contract")
        output = args.output.resolve()
        repo = Path(__file__).resolve().parents[2]
        if repo in output.parents or output.exists() or output.suffix != ".mlpackage":
            p.error("Choose a new .mlpackage outside the repository")
        if args.native_fixtures:
            fixture = args.native_fixtures.resolve()
            if repo in fixture.parents or fixture.exists():
                p.error("Choose a new public-reference fixture outside the repository")
    import coremltools as ct
    import numpy as np
    import torch
    import torchaudio
    import imageio_ffmpeg

    register_view_as_lowering()
    torch.set_num_threads(2)
    config = json.loads((args.model_dir/"config.json").read_text())
    encoder = load_encoder(args.cat_source, config, args.model_dir/"best-3.pt")

    class BatchOne(torch.nn.Module):
        def __init__(self, model):
            super().__init__()
            self.model = model

        def forward(self, features):
            # Derive length from the input graph. One utterance, no padding.
            lengths = torch.ones_like(features[:, 0, 0], dtype=torch.long) * features.size(1)
            logits, _ = self.model(features, lengths)
            return torch.log_softmax(logits, dim=-1)

    adapter_metadata = None
    classes = 37
    if args.adapter_json:
        import hashlib
        from whistle_adapter_export import load, STATUS
        adapter = load(args.adapter_json)
        classes = len(adapter["phones"])

        class HiddenFrameBatchOne(torch.nn.Module):
            def __init__(self, model):
                super().__init__()
                self.model = model
                self.register_buffer("mean", torch.tensor(adapter["mean"],dtype=torch.float32))
                self.register_buffer("std", torch.tensor(adapter["std"],dtype=torch.float32))
                self.first = torch.nn.Linear(512,128)
                self.last = torch.nn.Linear(128,classes)
                with torch.no_grad():
                    self.first.weight.copy_(torch.tensor(adapter["weight1"]).reshape(128,512))
                    self.first.bias.copy_(torch.tensor(adapter["bias1"]))
                    self.last.weight.copy_(torch.tensor(adapter["weight2"]).reshape(classes,128))
                    self.last.bias.copy_(torch.tensor(adapter["bias2"]))

            def classify(self, hidden):
                return torch.log_softmax(self.last(torch.relu(self.first((hidden-self.mean)/self.std))),dim=-1)

            def forward(self, features):
                lengths = torch.ones_like(features[:,0,0],dtype=torch.long)*features.size(1)
                hidden, _ = self.model.impl_forward(features,lengths)
                return self.classify(hidden)

        wrapper = HiddenFrameBatchOne(encoder).eval()
        with torch.no_grad():
            for row in adapter["synthetic_probes"]:
                got = wrapper.classify(torch.tensor(row["hidden"],dtype=torch.float32))
                torch.testing.assert_close(got,torch.tensor(row["log_probabilities"]),atol=1e-4,rtol=1e-4)
        adapter_metadata = {
            "adapter_status": STATUS,
            "adapter_sha256": hashlib.sha256(args.adapter_json.read_bytes()).hexdigest(),
            "dictionary_sha256": adapter["provenance"]["dictionary_sha256"],
            "phone_inventory_json": json.dumps(adapter["phones"],ensure_ascii=False,separators=(",",":")),
            "class_count": str(classes),
            "blank_id":"0",
            "representation":"w23_hidden_frame_adapter",
            "human_error_labels":"false",
            "production_enabled":"false"
        }
    else:
        wrapper = BatchOne(encoder).eval()
    probes = []
    pcm_by_prompt = {}
    manifest = json.loads(args.manifest.read_text())
    selected = select(manifest, args.manifest.parent, PROMPTS + CONTRAST_PROMPTS)
    if set(selected) != set(PROMPTS + CONTRAST_PROMPTS):
        raise ValueError("Incomplete original reference cohort")
    with tempfile.TemporaryDirectory() as tmp:
        for prompt, path in selected.items():
            wav = Path(tmp)/"sample.wav"
            subprocess.run([imageio_ffmpeg.get_ffmpeg_exe(), "-nostdin", "-v", "error", "-y",
                            "-i", str(path), "-ac", "1", "-ar", "16000",
                            "-c:a", "pcm_s16le", str(wav)], check=True, timeout=30)
            with wave.open(str(wav), "rb") as f:
                if not 0 < f.getnframes() <= 160000:
                    raise ValueError("Reference outside bounded duration")
                pcm = torch.from_numpy(np.frombuffer(f.readframes(f.getnframes()),
                                                     dtype="<i2").astype(np.float32)).unsqueeze(0)
            if args.native_fixtures:
                pcm_by_prompt[prompt] = pcm[0].to(torch.int16).tolist()
            features = torchaudio.compliance.kaldi.fbank(pcm, num_mel_bins=80, sample_frequency=16000,
                                                         dither=0.0, frame_length=25.0, frame_shift=10.0)
            probes.append((prompt, features.unsqueeze(0)))
    generator = torch.Generator().manual_seed(4107)
    for frames in (8, 17, 64, 101, 255, 998):
        probes.append((f"shape-{frames}", torch.randn(1, frames, 80, generator=generator)))
    with torch.no_grad():
        traced = torch.jit.trace(wrapper, probes[0][1], check_trace=False)
        expected = []
        for name, features in probes:
            ref = wrapper(features).detach().cpu().numpy()
            result = traced(features).detach().cpu().numpy()
            if ref.shape != result.shape or ref.shape[0] != 1 or ref.shape[-1] != classes:
                raise ValueError(f"Trace shape mismatch: {name}")
            np.testing.assert_allclose(result, ref, atol=1e-4, rtol=1e-4)
            expected.append(ref)
    print(json.dumps({"stage":"TRACE_PARITY_PASS", "probes":len(probes)}, ensure_ascii=False), flush=True)
    if args.native_fixtures:
        fixtures = [{"name": name, "pcm16": pcm_by_prompt[name], "expected": ref[0].tolist()}
                    for (name, _), ref in zip(probes, expected) if name in pcm_by_prompt]
        if len(fixtures) != len(selected):
            raise ValueError("Incomplete native public audio fixtures")
        with args.native_fixtures.open("x", encoding="utf-8") as f:
            contract = {"schema": 1, "model_revision": REVISION, "fixtures": fixtures}
            if adapter_metadata:
                contract.update(schema=2, adapter_sha256=adapter_metadata["adapter_sha256"],
                                classes=classes, production_enabled=False)
            json.dump(contract, f, ensure_ascii=False, allow_nan=False, separators=(",", ":"))

    # A flexible time axis keeps original utterance lengths. FP32 is the
    # initial reference conversion; FP16/quantization needs separate evidence.
    t0 = time.perf_counter()
    package = ct.convert(
        traced,
        convert_to="mlprogram",
        inputs=[ct.TensorType(name="features",
                    shape=ct.Shape(shape=(1, ct.RangeDim(lower_bound=8, upper_bound=998,
                                                        default=100), 80)),
                    dtype=np.float32)],
        outputs=[ct.TensorType(name="log_probabilities", dtype=np.float32)],
        minimum_deployment_target=ct.target.iOS17,
        compute_precision=ct.precision.FLOAT32,
        compute_units=ct.ComputeUnit.CPU_ONLY,
    )
    conversion_ms = (time.perf_counter()-t0)*1000
    package.author = "Research-only Path to Polish candidate"
    package.short_description = "Unlabelled 37-class encoder; NOT a pronunciation grader."
    package.user_defined_metadata.update({"model_revision":REVISION, "cat_revision":CAT_REVISION,
        "weights_sha256":WEIGHTS_SHA, "frontend":"raw_fbank_research_only",
        "tokenizer_verified":"false", "learner_grade":"disabled"})
    if adapter_metadata:
        package.short_description = "Development-only W23 phone adapter; NOT a calibrated pronunciation grader."
        package.user_defined_metadata.update(adapter_metadata)
    rows = []
    for (name, features), ref in zip(probes, expected):
        times = []
        for _ in range(2):
            t0 = time.perf_counter()
            result = package.predict({"features":features.detach().cpu().numpy()})["log_probabilities"]
            times.append(round((time.perf_counter()-t0)*1000,2))
        if result.shape != ref.shape or not np.isfinite(result).all():
            raise ValueError(f"Core ML output shape/finite check failed: {name}")
        delta = np.abs(result-ref)
        # This is a numerical parity criterion, not a grading tolerance.
        np.testing.assert_allclose(result, ref, atol=0.02, rtol=0.002)
        rows.append({"input":name,"frames":features.shape[1],"output_frames":result.shape[1],
                     "max_abs_delta":float(delta.max()),"mean_abs_delta":float(delta.mean()),
                     "inference_ms":times})
    # Persist only after the actual converted candidate passes parity.
    package.save(str(args.output))
    print(json.dumps({"status":"COREML_W23_ADAPTER_NUMERICAL_PARITY_PASS" if adapter_metadata else "COREML_UNLABELLED_NUMERICAL_PARITY_PASS",
                      "adapter_sha256": adapter_metadata["adapter_sha256"] if adapter_metadata else None,
                      "classes":classes,
                      "revision":REVISION,"conversion_ms":round(conversion_ms,2),
                      "package_bytes":sum(f.stat().st_size for f in args.output.rglob("*") if f.is_file()),
                      "runtime":"macOS CPU only","probes":rows,
                      "tokenizer_identity_established":False,"learner_grade":None},
                     ensure_ascii=False,allow_nan=False), flush=True)
    if args.compression_study:
        # Keep the already-verified FP32 witness intact. Experimental variants
        # are evaluated against exactly the same original PyTorch outputs.
        from posterior_reference import speech_vectors, distance
        import gc

        def measure(candidate, variant):
            candidate.user_defined_metadata.update({
                "model_revision": REVISION, "cat_revision": CAT_REVISION,
                "weights_sha256": WEIGHTS_SHA, "frontend": "raw_fbank_research_only",
                "tokenizer_verified": "false", "learner_grade": "disabled",
                "representation": variant
            })
            destination = args.output.with_name("Whistle-" + variant + ".mlpackage")
            candidate.save(str(destination))
            measurements = []
            valid = True
            for (name, features), ref in zip(probes, expected):
                values = features.detach().cpu().numpy()
                elapsed = []
                for _ in range(2):
                    started = time.perf_counter()
                    output = candidate.predict({"features": values})["log_probabilities"]
                    elapsed.append(round((time.perf_counter()-started)*1000, 2))
                if output.shape != ref.shape or not np.isfinite(output).all():
                    raise ValueError(f"{variant}: invalid output for {name}")
                delta = np.abs(output-ref)
                parity = bool(np.allclose(output, ref, atol=0.02, rtol=0.002))
                valid = valid and parity
                # Argmax stability and posterior distance are descriptive,
                # not a phoneme or correctness score; all IDs remain unlabelled.
                ref_classes = ref.argmax(axis=-1)
                candidate_classes = output.argmax(axis=-1)
                ref_speech = speech_vectors(ref[0].tolist())
                candidate_speech = speech_vectors(output[0].tolist())
                posterior_delta = distance(ref_speech, candidate_speech)
                measurements.append({
                    "input": name, "frames": int(features.shape[1]),
                    "output_frames": int(output.shape[1]),
                    "max_abs_delta": float(delta.max()),
                    "mean_abs_delta": float(delta.mean()),
                    "argmax_agreement": float((ref_classes==candidate_classes).mean()),
                    "posterior_distance": posterior_delta,
                    "strict_fp32_tolerance_pass": parity,
                    "inference_ms": elapsed
                })
            print(json.dumps({
                "status": "COREML_COMPRESSION_RESEARCH_ONLY",
                "representation": variant,
                "package_bytes": sum(f.stat().st_size for f in destination.rglob("*") if f.is_file()),
                "strict_fp32_tolerance_pass": valid, "probes": measurements,
                "runtime": "macOS CPU only", "learner_grade": None
            }, ensure_ascii=False, allow_nan=False), flush=True)

        # A failed compression candidate is recorded rather than concealing
        # the independent FP32 witness. No relaxed accuracy gate or deployment.
        for variant in ("fp16_compute", "int8_weights"):
            candidate = None
            try:
                if variant == "fp16_compute":
                    candidate = ct.convert(
                        traced, convert_to="mlprogram",
                        inputs=[ct.TensorType(name="features",
                            shape=ct.Shape(shape=(1, ct.RangeDim(lower_bound=8,
                                upper_bound=998, default=100), 80)), dtype=np.float32)],
                        outputs=[ct.TensorType(name="log_probabilities", dtype=np.float32)],
                        minimum_deployment_target=ct.target.iOS17,
                        compute_precision=ct.precision.FLOAT16,
                        compute_units=ct.ComputeUnit.CPU_ONLY
                    )
                else:
                    config = ct.optimize.coreml.OptimizationConfig(
                        global_config=ct.optimize.coreml.OpLinearQuantizerConfig(
                            mode="linear_symmetric", dtype="int8",
                            granularity="per_channel", weight_threshold=2048
                        )
                    )
                    candidate = ct.optimize.coreml.linear_quantize_weights(package, config)
                measure(candidate, variant)
            except Exception as exc:
                print(json.dumps({"status":"COREML_COMPRESSION_CANDIDATE_FAILED",
                    "representation":variant,"error_type":type(exc).__name__,
                    "reason":str(exc)[:500],"learner_grade":None}), flush=True)
            finally:
                del candidate
                gc.collect()



if __name__=="__main__":
    main()
