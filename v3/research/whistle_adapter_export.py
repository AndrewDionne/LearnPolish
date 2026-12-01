"""Local-only serialization contract for the frozen W23 hidden-frame adapter.

No source recordings, training feature rows, speaker IDs, learner grades,
or recovered encoder token IDs are emitted. Never upload the resulting
weights to GitHub or bundle them into a release without a license review.
"""
import hashlib
import json
import math
from pathlib import Path

from whistle_inference import REVISION, CAT_REVISION, WEIGHTS_SHA
from whistle_cross_recording import DATASET_REVISION

SCHEMA = 1
STATUS = "W23_HIDDEN_FRAME_DEVELOPMENT_ONLY"
DICTIONARY_SHA = "dd733a494f686d4902eeea53ddc8660e0059c2962987e3095982911f13a44068"
WIDTH, HIDDEN = 512, 128
MAX_BYTES = 8_000_000


def private_destination(path):
    path = Path(path).expanduser().resolve()
    repo = Path(__file__).resolve().parents[2]
    if path == repo or repo in path.parents or path.suffix != ".json":
        raise ValueError("Choose a JSON file outside the repository")
    if not path.parent.is_dir() or path.exists():
        raise ValueError("Choose a new file in an existing private directory")
    return path


def finite_vector(v, n):
    return isinstance(v, list) and len(v) == n and all(
        type(x) in (int, float) and math.isfinite(x) and abs(x) <= 1e6 for x in v)


def validate(value):
    p = value.get("provenance", {})
    phones = value.get("phones", [])
    if (value.get("schema") != SCHEMA or value.get("status") != STATUS
            or value.get("production_enabled") is not False
            or value.get("learner_grade") is not None
            or p.get("base_model_revision") != REVISION or p.get("cat_revision") != CAT_REVISION
            or p.get("weights_sha256") != WEIGHTS_SHA or p.get("dataset_revision") != DATASET_REVISION
            or p.get("dictionary_sha256") != DICTIONARY_SHA
            or p.get("human_error_labels") is not False or p.get("base_training_overlap_unknown") is not True
            or p.get("production_enabled") is not False or p.get("learner_grade") is not None
            or p.get("torch_version") != "2.6.0" or p.get("epochs") != 60
            or type(p.get("seed")) is not int):
        raise ValueError("Invalid frozen candidate provenance")
    for key in ("archive_sha256", "splits_sha256", "dev_archive_sha256", "manifest_sha256"):
        x = p.get(key)
        if not isinstance(x, str) or len(x) != 64 or any(c not in "0123456789abcdef" for c in x):
            raise ValueError("Missing input digest")
    if (not isinstance(phones,list) or not 2 <= len(phones) <= 128 or phones[0] != ""
            or any(not isinstance(x,str) or not 1 <= len(x) <= 24 for x in phones[1:])
            or len(set(phones)) != len(phones) or phones[1:] != sorted(phones[1:])):
        raise ValueError("Invalid independent adapter phone inventory")
    c = len(phones)
    for name,n in (("mean",WIDTH),("std",WIDTH),("weight1",WIDTH*HIDDEN),
                   ("bias1",HIDDEN),("weight2",HIDDEN*c),("bias2",c)):
        if not finite_vector(value.get(name), n):
            raise ValueError("Invalid "+name)
    if any(x < 0.09999999 for x in value["std"]):
        raise ValueError("Invalid feature normalization")
    probes = value.get("synthetic_probes")
    if not isinstance(probes,list) or len(probes) != 3:
        raise ValueError("Missing synthetic parity probes")
    for row in probes:
        if not finite_vector(row.get("hidden"),WIDTH) or not finite_vector(row.get("log_probabilities"),c):
            raise ValueError("Invalid synthetic parity probe")
    return value


def load(path):
    path = Path(path)
    if path.stat().st_size > MAX_BYTES:
        raise ValueError("Adapter exceeds maximum size")
    return validate(json.loads(path.read_text(encoding="utf-8")))


def export_hidden_frame(path, adapter, mean, std, vocab, provenance):
    import torch
    import torch.nn.functional as F
    path = private_destination(path)
    if not torch.__version__.split("+")[0] == "2.6.0":
        raise ValueError("Use the pinned W23 PyTorch 2.6.0 environment")
    if sorted(vocab.values()) != list(range(1,len(vocab)+1)):
        raise ValueError("Unexpected adapter class order")
    phones = [""] + [p for p,i in sorted(vocab.items(),key=lambda x:x[1])]
    def flat(x):
        return x.detach().cpu().contiguous().reshape(-1).tolist()
    with torch.no_grad():
        # Deterministic generated vectors, NOT sampled training features.
        hidden = torch.stack([torch.zeros(WIDTH), torch.linspace(-1,1,WIDTH),
                              torch.sin(torch.arange(WIDTH,dtype=torch.float32)*0.13)])
        expected = F.log_softmax(adapter((hidden-mean)/std),dim=-1)
    value = validate({
        "schema":SCHEMA,"status":STATUS,"production_enabled":False,"learner_grade":None,
        "provenance":{**provenance,"cat_revision":CAT_REVISION,"weights_sha256":WEIGHTS_SHA,
                      "torch_version":torch.__version__.split("+")[0]},
        "phones":phones,"mean":flat(mean),"std":flat(std),
        "weight1":flat(adapter[0].weight),"bias1":flat(adapter[0].bias),
        "weight2":flat(adapter[3].weight),"bias2":flat(adapter[3].bias),
        "synthetic_probes":[{"hidden":flat(x),"log_probabilities":flat(y)}
                            for x,y in zip(hidden,expected)]
    })
    raw=json.dumps(value,ensure_ascii=False,allow_nan=False,sort_keys=True,separators=(",",":")).encode()
    if len(raw)>MAX_BYTES: raise ValueError("Adapter exceeds maximum size")
    # Exclusive creation; no silent replacement or world-readable permissions.
    import os
    fd=os.open(path,os.O_WRONLY|os.O_CREAT|os.O_EXCL,0o600)
    with os.fdopen(fd,"wb") as stream: stream.write(raw)
    load(path)
    return {"schema":SCHEMA,"sha256":hashlib.sha256(raw).hexdigest(),
            "bytes":len(raw),"classes":len(phones),"synthetic_probes":3,
            "production_enabled":False,"local_only":True}
