"""Inspect a public Whistle checkpoint without executing model/tokenizer code.

Only JSON metadata and torch weights_only load; no unsafe pickle fallback.
This is model portability research, not inference or learner assessment.
"""
import argparse
import hashlib
import json
from pathlib import Path
from collections import OrderedDict
from collections.abc import Mapping


def sha256(path):
    with path.open("rb") as f:
        return hashlib.file_digest(f, "sha256").hexdigest()


def metadata(config, hyper):
    if not isinstance(config, dict) or not isinstance(hyper, dict):
        raise ValueError("Expected upstream JSON objects")
    # Report upstream structure verbatim, not an inferred architecture.
    return {"config": config, "hyper_parameters": hyper}


def inspect_checkpoint(path):
    import torch
    # The pinned public checkpoint uses the historical typing.OrderedDict
    # global. Map only that alias to the standard library container; never
    # permit arbitrary classes or fall back to unrestricted pickle.
    globals_found = torch.serialization.get_unsafe_globals_in_checkpoint(path)
    unsupported = sorted(set(globals_found) - {"typing.OrderedDict"})
    if unsupported:
        raise ValueError("Unapproved checkpoint globals: " + ", ".join(unsupported))
    with torch.serialization.safe_globals([(OrderedDict, "typing.OrderedDict")]):
        checkpoint = torch.load(path, map_location="cpu", weights_only=True)
    if not isinstance(checkpoint, Mapping):
        raise ValueError("Checkpoint is not a mapping")
    candidates = []
    if checkpoint and all(isinstance(v, torch.Tensor) for v in checkpoint.values()):
        candidates.append(("root", checkpoint))
    for name, value in checkpoint.items():
        if isinstance(value, Mapping) and value and all(isinstance(v, torch.Tensor) for v in value.values()):
            candidates.append((str(name), value))
    if len(candidates) != 1:
        raise ValueError("Could not uniquely identify a tensor state dict")
    name, tensors = candidates[0]
    groups = {}
    for key, value in tensors.items():
        prefix = str(key).split(".")[0]
        groups[prefix] = groups.get(prefix, 0) + value.numel()
    return {"state_dict": name, "tensor_count": len(tensors),
            "parameter_elements_including_buffers": sum(t.numel() for t in tensors.values()),
            "tensor_bytes": sum(t.numel() * t.element_size() for t in tensors.values()),
            "groups": groups,
            "first_tensor_shapes": [{"key": str(k), "shape": list(v.shape), "dtype": str(v.dtype)}
                                    for k, v in list(tensors.items())[:20]],
            "last_tensor_shapes": [{"key": str(k), "shape": list(v.shape), "dtype": str(v.dtype)}
                                   for k, v in list(tensors.items())[-12:]]}


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--model-dir", type=Path, required=True)
    p.add_argument("--revision", required=True)
    args = p.parse_args()
    files = [args.model_dir / n for n in ("config.json", "hyper-p.json", "best-3.pt")]
    if not all(f.is_file() for f in files):
        raise ValueError("Missing explicit local model files")
    config, hyper = [json.loads(f.read_text(encoding="utf-8")) for f in files[:2]]
    # Publish JSON structure before attempting tensor loading, even if the
    # upstream serialization requires an unsupported global.
    print(json.dumps({"status": "WHISTLE_METADATA_ONLY", "revision": args.revision,
                      "metadata": metadata(config, hyper)}, ensure_ascii=False), flush=True, file=__import__("sys").stderr)
    report = {"status": "WHISTLE_PORTABILITY_RESEARCH_ONLY", "revision": args.revision,
              "files": {f.name: {"sha256": sha256(f), "bytes": f.stat().st_size} for f in files},
              "metadata": metadata(config, hyper),
              "checkpoint": inspect_checkpoint(files[2]),
              "inference_executed": False, "learner_grade": None}
    print(json.dumps(report, ensure_ascii=False, indent=2, allow_nan=False))


if __name__ == "__main__":
    main()
