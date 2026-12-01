"""Stage ONLY the verified development files for private iPhone transfer.

No download, model fit, audio/corpus transfer, upload, or modification of the
prepared candidate. Run after prepare_w23_local.sh has completed successfully.
"""
import argparse
import hashlib
import json
from pathlib import Path
import stat
import zipfile

REPO = Path(__file__).resolve().parents[2]
FILES = ("receipt.json", "w23-public-fixtures.json", "w23-draft-targets.json")
NAMES = {"tak","nie","dzień dobry","dziękuję","proszę","przepraszam","sto","sześć",
         "siedem","cztery","pięć","lublin","łotwa"}

def digest(value, count=64):
    return isinstance(value,str) and len(value)==count and all(c in "0123456789abcdef" for c in value)

def bounded(path, limit):
    if path.is_symlink() or not path.is_file() or not 0<path.stat().st_size<=limit:
        raise ValueError("Invalid candidate file: "+path.name)
    raw=path.read_bytes()
    if not 0<len(raw)<=limit: raise ValueError("Candidate file changed size")
    return raw

def external(path):
    path=Path(path).expanduser().resolve()
    if path==REPO or REPO in path.parents: raise ValueError("Use a private location outside the repository")
    return path

def inspect(folder):
    receipt=json.loads(bounded(folder/"receipt.json",16_384))
    adapter=receipt.get("adapter_sha256")
    classes=receipt.get("classes")
    if (receipt.get("status")!="W23_LOCAL_PRODUCT_CANDIDATE_PREPARED"
            or receipt.get("production_enabled") is not False or receipt.get("learner_grade","missing") is not None
            or not digest(adapter) or not digest(receipt.get("source_commit"),40)
            or type(classes) is not int or not 3<=classes<=128
            or receipt.get("native_public_pcm_probes")!=13 or receipt.get("native_reviewed_targets")!=0):
        raise ValueError("Expected complete, ungraded native-verified candidate receipt")
    raw=bounded(folder/"w23-draft-targets.json",4_000_000)
    if hashlib.sha256(raw).hexdigest()!=receipt.get("draft_target_sha256"):
        raise ValueError("Draft targets do not match receipt")
    draft=json.loads(raw)
    if draft.get("adapter_sha256")!=adapter or draft.get("document",{}).get("status")!="research_only":
        raise ValueError("Draft target identity mismatch")
    fixtures=json.loads(bounded(folder/"w23-public-fixtures.json",20_000_000))
    rows=fixtures.get("fixtures",[])
    if (fixtures.get("schema")!=2 or fixtures.get("adapter_sha256")!=adapter
            or fixtures.get("classes")!=classes or fixtures.get("production_enabled") is not False
            or len(rows)!=13 or {r.get("name") for r in rows}!=NAMES):
        raise ValueError("Public fixture identity mismatch")
    native=json.loads(bounded(folder/"native-w23-receipt.json",1_000_000))
    if (native.get("status")!="NATIVE_W23_PUBLIC_PCM_PARITY_PASS"
            or native.get("adapterSHA256")!=adapter or native.get("classes")!=classes
            or native.get("runtime")!="macOS" or native.get("compute")!="cpu"
            or len(native.get("rows",[]))!=13 or {r.get("name") for r in native["rows"]}!=NAMES):
        raise ValueError("Missing matching actual Mac native witness")
    package=folder/"WhistleW23.mlpackage"
    if package.is_symlink() or not package.is_dir():
        raise ValueError("Missing original package")
    items=[]; total=0; count=0
    for path in sorted(package.rglob("*")):
        count+=1
        if count>128 or path.is_symlink(): raise ValueError("Unexpected package entry")
        mode=path.stat().st_mode
        if stat.S_ISDIR(mode): continue
        if not stat.S_ISREG(mode): raise ValueError("Unexpected package file type")
        total+=path.stat().st_size
        if total>450_000_000: raise ValueError("Oversized package")
        items.append(path)
    if not 300_000_000<=total<=450_000_000 or total!=receipt.get("package_bytes"):
        raise ValueError("Package byte count does not match the verified FP32 receipt")
    return receipt,items

def stage(folder, output):
    folder,output=external(folder),external(output)
    if output.exists() or output.suffix!=".zip" or not output.parent.is_dir():
        raise ValueError("Choose a new private .zip file")
    receipt,items=inspect(folder)
    root="PTP-W23-"+receipt["adapter_sha256"][:12]
    import os
    fd=os.open(output,os.O_WRONLY|os.O_CREAT|os.O_EXCL,0o600)
    try:
        with os.fdopen(fd,"wb") as stream, zipfile.ZipFile(stream,"w",compression=zipfile.ZIP_DEFLATED,compresslevel=1) as archive:
            for path in [folder/name for name in FILES]+items:
                archive.write(path,root+"/"+path.relative_to(folder).as_posix())
    except BaseException:
        output.unlink(missing_ok=True)
        raise
    return {"status":"W23_PRIVATE_PHONE_TRANSFER_PREPARED",
            "adapter_sha256":receipt["adapter_sha256"],"zip_bytes":output.stat().st_size,
            "folder":root,"production_enabled":False}

if __name__=="__main__":
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("candidate",type=Path)
    p.add_argument("output",type=Path)
    args=p.parse_args()
    print(json.dumps(stage(args.candidate,args.output)))
