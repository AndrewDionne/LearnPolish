"""Second adapter experiment: frozen Polish features versus final logits.

The previously reported W15 held-out cohort is now exploratory validation,
not a new final test. Reserve new words AND speakers not used in W15. Model
selection uses validation only. Public forced-aligned word labels plus a
canonical dictionary are not human-annotated pronunciation errors.
"""
import argparse
from collections import defaultdict
import csv
import io
import json
from pathlib import Path, PurePosixPath
import random
import subprocess
import tarfile
import tempfile
import time
import wave

from dictionary_coverage import dictionary, normalize, words
from whistle_cross_recording import cohort, clip_key, digest, DATASET_REVISION, MAX_SPLIT_BYTES
from whistle_ctc_adapter import (select_metadata, role, greedy, edit_distance,
                                  minimum_frames, SEED)
from whistle_inference import load_encoder, REVISION, sha
from reference_smoke import PROMPTS, CONTRAST_PROMPTS

CAPS = {"development": 6, "validation": 4, "reserved": 4}
LIMITS = {"development": 250, "validation": 40, "reserved": 60}
MINIMUM = {"development": 80, "validation": 20, "reserved": 20}
EPOCHS = 60
CANDIDATES = ("logits_frame", "logits_context", "hidden_frame", "hidden_context")


def partition(archive, entries, lesson_words, prior_words, prior_speakers):
    eligible = {w: next(iter(v)) for w,v in entries.items()
                if len(v)==1 and 2<=len(next(iter(v)))<=12}
    # All words sampled in W15, including original references, are ineligible
    # for the new reserve. Reuse its previously held-out words for validation.
    previous = set(prior_words["development"]+prior_words["held_out"])
    previous.update(PROMPTS+CONTRAST_PROMPTS)
    validation = set(prior_words["held_out"])
    prior_all = set().union(*prior_speakers.values())
    def word_role(w):
        if w in validation: return "validation"
        if role(w,"ptp-adapter-word-v1:")=="development" and w not in previous-set(prior_words["development"]):
            return "development"
        if w not in previous: return "reserved"
        return None
    def speaker_role(s):
        if role(s,"ptp-adapter-speaker-v1:")=="development":
            return "development"
        if s in prior_speakers["held_out"]: return "validation"
        if s not in prior_all: return "reserved"
        return None
    records={}
    speakers=defaultdict(set)
    if not 0<archive.stat().st_size<=MAX_SPLIT_BYTES:
        raise ValueError("Invalid metadata archive")
    found=False
    with tarfile.open(archive,"r:gz") as tar:
        for member in tar:
            if not member.isfile() or PurePosixPath(member.name).name!="test.csv":
                continue
            if found or member.size>MAX_SPLIT_BYTES: raise ValueError("Unexpected metadata")
            found=True
            reader=csv.reader(io.TextIOWrapper(tar.extractfile(member),encoding="utf-8-sig"))
            next(reader,None)
            for row in reader:
                if len(row)!=5: raise ValueError("Unexpected metadata schema")
                path,word,valid,speaker,_=row
                word=normalize(word.strip())
                if (word not in eligible or valid.strip().lower() not in ("true","1")
                        or not speaker or speaker.upper()=="NA"):
                    continue
                split=word_role(word)
                if split is None or speaker_role(speaker)!=split: continue
                key=clip_key(path)
                if key in records or len(records)>=500_000: raise ValueError("Duplicate/excess metadata")
                records[key]=(word,split,speaker)
                speakers[(word,split)].add(speaker)
    if not found: raise ValueError("Missing test metadata")
    selected={}
    for split,limit in LIMITS.items():
        candidates=[w for (w,s),group in speakers.items() if s==split and len(group)>=3]
        candidates.sort(key=lambda w:(w not in lesson_words,digest("ptp-adapter-v2-select:"+w)))
        selected[split]=candidates[:limit]
    wanted=set(sum(selected.values(),[]))
    return {k:v for k,v in records.items() if v[0] in wanted},selected,eligible


def main():
    p=argparse.ArgumentParser(description=__doc__)
    for key in ("model-dir","cat-source","manifest","dictionary","splits","archive"):
        p.add_argument("--"+key,type=Path,required=True)
    p.add_argument('--minimal-pairs', action='store_true',
                   help='New disjoint lexical contrast evaluation; old reserve is not a new test')
    p.add_argument('--contrast-dev-archive', type=Path,
                   help='Evaluate fixed W20 winner on a new public dev shard, excluding W20 samples')
    p.add_argument('--counterfactual', action='store_true',
                   help='Evaluate hypothetical one-phone substitutions on new dev words')
    p.add_argument("--local-adapter-export", type=Path,
                   help="Export pinned W23 hidden-frame adapter to a private development directory only")
    args=p.parse_args()
    if args.local_adapter_export and not args.counterfactual:
        p.error("--local-adapter-export requires the fixed W23 counterfactual configuration")
    if args.local_adapter_export:
        from whistle_adapter_export import private_destination
        private_destination(args.local_adapter_export)
    if args.counterfactual and not args.contrast_dev_archive:
        p.error('--counterfactual requires --contrast-dev-archive')
    if args.contrast_dev_archive and not args.minimal_pairs:
        p.error('--contrast-dev-archive requires --minimal-pairs')
    import torch
    import torchaudio
    import numpy as np
    import imageio_ffmpeg
    import torch.nn.functional as F
    from torch import nn
    torch.set_num_threads(2)
    if args.minimal_pairs:
        torch.manual_seed(SEED)
        torch.use_deterministic_algorithms(True)
    manifest=json.loads(args.manifest.read_text())
    lesson_words={w for l in manifest["lessons"] for item in l["items"] for w in words(item["polish"])}
    entries=dictionary(args.dictionary.read_text(encoding="utf-8-sig"),upstream_mfa=True)
    # Reconstruct the exact old cohort, including its selected speaker IDs,
    # privately. This prevents accidentally recycling W15 test recordings.
    lookup,prior_words,_=select_metadata(args.splits,entries,lesson_words)
    old,_=cohort([args.archive],lookup,caps={"development":4,"held_out":4})
    prior_speakers={s:set() for s in ("development","held_out")}
    for (_,s),pool in old.items(): prior_speakers[s].update(pool)
    del old,lookup
    lookup,selected,targets=partition(args.splits,entries,lesson_words,prior_words,prior_speakers)
    base={"base_model_revision":REVISION,"dataset_revision":DATASET_REVISION,
          "dictionary_sha256":sha(args.dictionary),"archive_sha256":sha(args.archive),
          "human_error_labels":False,"base_training_overlap_unknown":True,
          "learner_grade":None,"production_enabled":False}
    if any(len(selected[s])<MINIMUM[s] for s in CAPS):
        print(json.dumps({**base,"status":"INSUFFICIENT_V2_METADATA",
                          "selected_words":{s:len(w) for s,w in selected.items()}}))
        return
    pools,speaker_counts=cohort([args.archive],lookup,caps=CAPS)
    reserve_speakers=set().union(*(set(pool) for (w,s),pool in pools.items() if s=="reserved"))
    if reserve_speakers & set().union(*prior_speakers.values()):
        raise ValueError("Prior cohort speaker leakage")
    if set(selected["reserved"])&set(sum(prior_words.values(),[])+list(PROMPTS+CONTRAST_PROMPTS)):
        raise ValueError("Prior cohort word leakage")
    contrast_pairs=[]
    counterfactual_groups=[]
    counterfactual_inventory=[]
    usable_contrast_speakers=defaultdict(set)
    if args.minimal_pairs:
        from whistle_minimal_pairs import metadata as contrast_metadata, CAP
        from whistle_cross_recording import metadata as prior_retrieval_metadata
        # Reconstruct all prior sampled speaker identities privately,
        # including W10 retrieval and the already-viewed W16 reserve.
        prior_retrieval,_=cohort([args.archive],prior_retrieval_metadata(args.splits))
        excluded_speakers=set().union(*prior_speakers.values())
        excluded_speakers.update(s for pool in pools.values() for s in pool)
        excluded_speakers.update(s for pool in prior_retrieval.values() for s in pool)
        del prior_retrieval
        excluded_words=set(sum(prior_words.values(),[])+sum(selected.values(),[]))
        excluded_words.update(PROMPTS+CONTRAST_PROMPTS)
        potential_phones={p for w in selected["development"] for p in targets[w]}
        lookup,contrast_pairs=contrast_metadata(args.splits,entries,excluded_words,
                                                excluded_speakers,potential_phones)
        if not contrast_pairs:
            print(json.dumps({**base,"status":"INSUFFICIENT_NEW_MINIMAL_PAIR_METADATA"}))
            return
        contrast_pools,counts=cohort([args.archive],lookup,caps={"contrast":CAP})
        if args.contrast_dev_archive:
            # Reconstruct and exclude every W20 selected word and speaker,
            # including unused/under-supported selected recordings.
            excluded_words.update(w for a,b,_ in contrast_pairs for w in (a,b))
            excluded_speakers.update(s for pool in contrast_pools.values() for s in pool)
            from whistle_minimal_pairs import available_audio_keys, PRIORITY_CONTRASTS
            available=available_audio_keys(args.contrast_dev_archive)
            if args.counterfactual:
                from whistle_counterfactual import metadata as counterfactual_metadata
                lookup,counterfactual_groups,counterfactual_inventory=counterfactual_metadata(
                    args.splits,entries,excluded_words,excluded_speakers,potential_phones,available)
                if not counterfactual_groups:
                    print(json.dumps({**base,"status":"INSUFFICIENT_COUNTERFACTUAL_METADATA",
                        "available_archive_clips":len(available),"inventory":counterfactual_inventory,
                        "dev_archive_sha256":sha(args.contrast_dev_archive)}))
                    return
            else:
                lookup,contrast_pairs=contrast_metadata(args.splits,entries,excluded_words,
                    excluded_speakers,potential_phones,split_name="dev",
                    contrasts=PRIORITY_CONTRASTS,available_keys=available)
                if not contrast_pairs:
                    print(json.dumps({**base,"status":"INSUFFICIENT_NEW_PRIORITY_CONTRAST_METADATA",
                        "available_archive_clips":len(available),
                        "dev_archive_sha256":sha(args.contrast_dev_archive)}))
                    return
            contrast_pools,counts=cohort([args.contrast_dev_archive],lookup,caps={"contrast":CAP})
        if any(s in excluded_speakers for pool in contrast_pools.values() for s in pool):
            raise ValueError("New contrast speaker leakage")
        selected["contrast"]=([row[0] for _,_,left,right in counterfactual_groups for row in left+right]
            if args.counterfactual else [w for a,b,_ in contrast_pairs for w in (a,b)])
        if set(selected["contrast"])&excluded_words:
            raise ValueError("New contrast lexical leakage")
        pools.update(contrast_pools)
        speaker_counts.update(counts)
    model=load_encoder(args.cat_source,json.loads((args.model_dir/"config.json").read_text()),
                       args.model_dir/"best-3.pt")
    rows={s:[] for s in selected}
    missing={s:0 for s in selected}
    verified=False
    with tempfile.TemporaryDirectory() as tmp:
        wav=Path(tmp)/"clip.wav"
        for split in rows:
            # Already-viewed reserve is excluded from new evaluation; it
            # contributes only to the identity exclusion above.
            if args.minimal_pairs and split=='reserved': continue
            for word in selected[split]:
                for speaker,(_,suffix,data) in pools[(word,split)].items():
                    path=Path(tmp)/("source"+suffix)
                    path.write_bytes(data)
                    subprocess.run([imageio_ffmpeg.get_ffmpeg_exe(),"-nostdin","-v","error","-y",
                        "-i",str(path),"-ac","1","-ar","16000","-c:a","pcm_s16le",str(wav)],
                        check=True,timeout=15,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
                    with wave.open(str(wav),"rb") as f:
                        if not 1600<=f.getnframes()<=160000:
                            missing[split]+=1
                            continue
                        pcm=torch.from_numpy(np.frombuffer(f.readframes(f.getnframes()),dtype="<i2")
                                             .astype(np.float32)).unsqueeze(0)
                    if not pcm.any():
                        missing[split]+=1
                        continue
                    feat=torchaudio.compliance.kaldi.fbank(pcm,num_mel_bins=80,
                          sample_frequency=16000,dither=0.0,frame_length=25.0,frame_shift=10.0)
                    with torch.no_grad():
                        x=feat.unsqueeze(0)
                        lengths=torch.tensor([len(feat)],dtype=torch.long)
                        hidden,lens=model.impl_forward(x,lengths)
                        logits=model.classifier(hidden)
                        if not verified:
                            actual,actual_lens=model(x,lengths)
                            torch.testing.assert_close(actual,logits,atol=1e-5,rtol=1e-5)
                            torch.testing.assert_close(actual_lens,lens)
                            verified=True
                        h=hidden[0,:int(lens[0])].contiguous()
                        z=torch.log_softmax(logits[0,:int(lens[0])],dim=-1).clamp(min=-30)
                    if (h.ndim!=2 or h.shape[1]!=512 or z.shape!=(len(h),37)
                            or not torch.isfinite(h).all() or not torch.isfinite(z).all()
                            or len(h)<minimum_frames(targets[word])):
                        missing[split]+=1
                        continue
                    rows[split].append((word,z,h))
                    if split=="contrast": usable_contrast_speakers[word].add(speaker)
    support={s:{"recordings":len(part),"words":len({w for w,_,_ in part}),
                "unusable_recordings":missing[s]} for s,part in rows.items()}
    if any(support[s]["words"]<MINIMUM[s] for s in CAPS if not (args.minimal_pairs and s=="reserved")):
        print(json.dumps({**base,"status":"INSUFFICIENT_V2_FEATURES","support":support}))
        return
    train=rows["development"]
    vocab={p:i+1 for i,p in enumerate(sorted({p for w,_,_ in train for p in targets[w]}))}
    def ids(w):
        return [vocab[p] for p in targets[w]] if all(p in vocab for p in targets[w]) else None
    def prepare(name):
        index=2 if name.startswith("hidden") else 1
        context=name.endswith("context")
        all_frames=torch.cat([r[index] for r in train])
        mean=all_frames.mean(dim=0)
        std=all_frames.std(dim=0,unbiased=False).clamp(min=0.1)
        def feature(row):
            x=(row[index]-mean)/std
            if not context: return x
            # Replicate local boundaries per utterance, before padding.
            return torch.cat((torch.cat((x[:1],x[:-1])),x,torch.cat((x[1:],x[-1:]))),dim=1)
        return feature,all_frames.shape[1]*(3 if context else 1),mean,std
    def evaluate(adapter,feature,part):
        edits=total=covered_edits=covered_phones=exact=unknown=0
        with torch.no_grad():
            for row in part:
                w=row[0]
                expected=ids(w)
                n=len(targets[w])
                total+=n
                if expected is None:
                    unknown+=1
                    edits+=n
                    continue
                predicted=greedy(adapter(feature(row)).argmax(dim=-1).tolist())
                e=edit_distance(predicted,expected)
                edits+=e
                covered_edits+=e
                covered_phones+=n
                exact+=predicted==expected
        return {"recordings":len(part),"unknown_phone_abstentions":unknown,
                "reference_phones":total,"edit_rate_including_unseen":edits/total if total else None,
                "covered_dictionary_per":covered_edits/covered_phones if covered_phones else None,
                "exact_sequences":exact}
    candidates={}
    fitted={}
    configurations = (("hidden_frame",) if args.contrast_dev_archive else
        CANDIDATES if not args.minimal_pairs else
        ('hidden_frame','hidden_linear','hidden_regularized'))
    for name in configurations:
        torch.manual_seed(SEED)
        rng=random.Random(SEED)
        feature,width,mean,std=prepare(name)
        epochs=25 if name=="hidden_regularized" else EPOCHS
        if name=="hidden_linear":
            adapter=nn.Sequential(nn.Dropout(0.20),nn.Linear(width,len(vocab)+1))
        else:
            adapter=nn.Sequential(nn.Linear(width,128),nn.ReLU(),
                nn.Dropout(0.35 if name=="hidden_regularized" else 0.1),
                nn.Linear(128,len(vocab)+1))
        optimizer=torch.optim.AdamW(adapter.parameters(),lr=0.002,
            weight_decay=0.05 if name=="hidden_regularized" else 0.01)
        order=list(range(len(train)))
        prepared=[(feature(r),ids(r[0])) for r in train]
        start=time.perf_counter()
        for epoch in range(epochs):
            adapter.train()
            rng.shuffle(order)
            for i in range(0,len(order),32):
                batch=[prepared[j] for j in order[i:i+32]]
                x=[r[0] for r in batch]
                y=[r[1] for r in batch]
                logits=F.log_softmax(adapter(nn.utils.rnn.pad_sequence(x,batch_first=True)),dim=-1).transpose(0,1)
                loss=F.ctc_loss(logits,torch.tensor([v for seq in y for v in seq]),
                    torch.tensor([len(v) for v in x]),torch.tensor([len(v) for v in y]),
                    blank=0,reduction="mean",zero_infinity=False)
                if not torch.isfinite(loss): raise ValueError("Nonfinite loss")
                optimizer.zero_grad()
                loss.backward()
                nn.utils.clip_grad_norm_(adapter.parameters(),5)
                optimizer.step()
        adapter.eval()
        candidates[name]={"parameters":sum(p.numel() for p in adapter.parameters()),"epochs":epochs,
                          "fit_ms":round((time.perf_counter()-start)*1000,2),
                          "development":evaluate(adapter,feature,train),
                          "validation":evaluate(adapter,feature,rows["validation"])}
        fitted[name]=(adapter,feature,mean,std)
    winner=min(configurations,key=lambda n:(candidates[n]["validation"]["edit_rate_including_unseen"],
                                        candidates[n]["parameters"],n))
    # Exactly one selected configuration evaluated on reserve; no architecture
    # selection or thresholds derived from this final report.
    chosen,feature,mean,std=fitted[winner]
    if args.minimal_pairs:
        from whistle_minimal_pairs import summarize
        def predict(row):
            with torch.no_grad():
                return F.log_softmax(chosen(feature(row)),dim=-1).tolist()
        if args.counterfactual:
            from whistle_counterfactual import summarize as summarize_counterfactual
            evidence=summarize_counterfactual(counterfactual_groups,rows['contrast'],vocab,predict,
                                             usable_contrast_speakers)
        else:
            evidence=summarize(contrast_pairs,rows['contrast'],ids,predict)
        export_receipt=None
        if args.local_adapter_export:
            from whistle_adapter_export import export_hidden_frame
            if winner != "hidden_frame": raise ValueError("Unexpected export configuration")
            export_receipt=export_hidden_frame(args.local_adapter_export, chosen, mean, std, vocab,
                provenance={**base,"splits_sha256":sha(args.splits),"dev_archive_sha256":sha(args.contrast_dev_archive),
                            "manifest_sha256":sha(args.manifest),"seed":SEED,"epochs":EPOCHS})
        print(json.dumps({**base,'status':'COUNTERFACTUAL_PHONE_PREFERENCE_RESEARCH_ONLY' if args.counterfactual else 'NEW_MINIMAL_PAIR_RESEARCH_ONLY',
            'counterfactual_inventory':counterfactual_inventory if args.counterfactual else None,
            'speaker_disjoint_from_prior_sampled_cohorts':True,
            'contrast_split':'dev' if args.contrast_dev_archive else 'test',
            'excluded_w20':bool(args.contrast_dev_archive),
            'dev_archive_sha256':sha(args.contrast_dev_archive) if args.contrast_dev_archive else None,
            'lexical_disjoint_from_prior_sampled_cohorts':True,
            'speaker_counts':speaker_counts,'support':support,
            'candidates':candidates,'selected_on_validation':winner,
            'new_contrast_evidence':evidence,'weights_exported':export_receipt is not None,
            'local_export_receipt':export_receipt,
            'original_tokenizer_recovered':False},ensure_ascii=False,allow_nan=False))
        return
    reserved=evaluate(chosen,feature,rows["reserved"])
    print(json.dumps({**base,"status":"CTC_ADAPTER_V2_RESEARCH_ONLY",
        "speaker_disjoint":True,"lexical_disjoint":True,"reserve_disjoint_from_w15":True,
        "speaker_counts":speaker_counts,"support":support,"fixed_epochs":EPOCHS,
        "phone_inventory_count":len(vocab),"candidates":candidates,"selected_on_validation":winner,
        "reserved":reserved,"weights_exported":False,"original_tokenizer_recovered":False},
        ensure_ascii=False,allow_nan=False))


if __name__=="__main__":
    main()
