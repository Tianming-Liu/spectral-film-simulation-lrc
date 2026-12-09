#!/usr/bin/env python3
"""Exercise the signed Debug app under an isolated home with workspace-only fixtures."""
import urllib.request
import copy
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import time
import uuid

ROOT = Path(__file__).resolve().parents[1]
APP = ROOT / "SpektraLab/app/SpektraLab"
NAME = "SpektraLab LR Bridge"
BIN = APP / f"build/LRBridge/Build/Products/Debug-maccatalyst/{NAME}.app/Contents/MacOS/{NAME}"
BUILD = ROOT / ".build/m2"
BUILD.mkdir(parents=True, exist_ok=True)

def uid():
    return str(uuid.uuid4()).upper()

def run_suite(work):
    home = work / "home"
    support = home / "Library/Application Support"
    lock = support / "SpektraLRBridge/active.lock"
    lock.parent.mkdir(parents=True)
    tmp = work / "tmp"
    tmp.mkdir()
    fixture = work / "untagged.png"
    recipes = work / "recipes"
    # Enforce isolation independently of the bridge's root-selection code.
    protected = [Path.home() / "Library/Application Support" / name for name in
                 ("com.spektralab.mac", "com.spektralab.mac.local", "SpektraLab")]
    policy = "(version 1)(allow default)" + "".join(
        f"(deny file-write* (subpath {json.dumps(str(path))}))" for path in protected)
    env = dict(os.environ, CFFIXED_USER_HOME=str(home), TMPDIR=str(tmp), TZ="Asia/Shanghai")
    witness = work / "tiff-check"
    module = APP / "Sources/Mac/LightroomBridge"
    subprocess.run(["xcrun", "swiftc", "-D", "SPK_LR_BRIDGE", ROOT / "scripts/bridge_tiff_check.swift",
                    module / "LightroomTIFF.swift", module / "LightroomSessionManifest.swift", "-o", witness], check=True)
    subprocess.run([witness, "fallback", work], check=True)
    subprocess.run([witness, "strip", APP / "build/SampleFrames/feed.jpg", fixture], check=True)
    cube = work / "Identity.cube"
    cube.write_text("LUT_3D_SIZE 2\n" + "".join(f"{r} {g} {b}\n" for b in range(2) for g in range(2) for r in range(2)))
    items = [dict(itemId=uid(), recipeKey=uid(), rawPath=str(fixture), lrPhotoUuid=uid(),
                  dateTimeOriginal="2020-03-04T05:06:07+05:30", newTiffPath=str(work / f"image-{i}.tif"),
                  virtualCopyName=f"Copy {i}") for i in range(2)]

    def launch(label, rows, status, *flags, mode="develop", launch_services=False, missing_session_id=False, deny_write=None):
        folder = work / label
        folder.mkdir()
        result = folder / "result.json"
        request = folder / "session.json"
        session_id = None if missing_session_id else uid()
        request.write_text(json.dumps(dict(version=1, sessionId=session_id, mode=mode,
            resultPath=str(result), recipeStoreDir=str(recipes), items=rows)))
        log = BUILD / (label + ".log")
        with log.open("w") as out:
            profile = policy
            if deny_write:
                profile += f"(deny file-write* (subpath {json.dumps(str(deny_write))}))"
            cmd = ["/usr/bin/sandbox-exec", "-p", profile, BIN]
            if launch_services:
                cmd = ["/usr/bin/open", "-n", "-W", "-a", BIN.parents[2], "--env", "CFFIXED_USER_HOME=" + str(home),
                       "--env", "TMPDIR=" + str(tmp), "--stderr", str(log), "--args"]
            proc = subprocess.run([*cmd, "--lr-session", request, "--lr-smoke-save", *flags],
                                  env=env, stdout=out, stderr=out, timeout=100)
        answer = json.loads(result.read_text()) if result.exists() else None
        assert answer and answer["status"] == status, (label, proc.returncode, answer, log)
        assert answer["version"] == 1 and answer["sessionId"] == session_id, (label, answer)
        assert proc.returncode == (1 if status in ["failed", "busy"] else 0), (label, proc.returncode)
        print(label, status, "exit", proc.returncode, flush=True)
        return answer["outputs"]

    launch("cancel", items, "cancelled", "--lr-smoke-cancel")
    launch("close-window", items, "cancelled", "--lr-smoke-close")
    launch("dirty-close-keep-editing", [dict(i, newTiffPath=str(work / f"dirty-{n}.tif")) for n, i in enumerate(items)], "completed", "--lr-smoke-dirty-close")
    launch("dirty-cancel", items, "cancelled", "--lr-smoke-dirty-cancel")
    launch("route-and-strip-keys", items, "cancelled", "--lr-smoke-navigation")
    launch("dirty-quit", items, "cancelled", "--lr-smoke-dirty-quit")
    day = launch("date-back-day-crossing", [dict(items[0], dateTimeOriginal="2020-03-04T00:30:00+14:00",
                 newTiffPath=str(work / "date-back.tif"))], "completed", "--lr-smoke-date")[0]
    subprocess.run([witness, "read-day", day["outputPath"]], check=True)
    launch("launch-services", [dict(items[0], newTiffPath=str(work / "open-wait.tif"))], "completed", launch_services=True)
    launch("missing-session-id", items, "failed", missing_session_id=True)
    launch("duplicate-item", [items[0], items[0]], "failed")
    # Two actual app processes, followed by a simulated crash. The contender may
    # only write its own result. A later successful launch sweeps the abandoned scratch.
    owner_dir = work / "owner"
    owner_dir.mkdir()
    owner_id = uid()
    request = owner_dir / "session.json"
    request.write_text(json.dumps(dict(version=1, sessionId=owner_id, mode="develop",
        resultPath=str(owner_dir / "result.json"), recipeStoreDir=str(recipes), items=items)))
    with (BUILD / "owner.log").open("w") as log:
        owner = subprocess.Popen(["/usr/bin/sandbox-exec", "-p", policy, BIN, "--lr-session", request],
                                 env=env, stdout=log, stderr=log)
        try:
            folder = lock.parent / "sessions" / owner_id
            for _ in range(200):
                if folder.exists():
                    break
                assert owner.poll() is None
                time.sleep(0.05)
            assert folder.exists() and json.loads(lock.read_text())["pid"] == owner.pid
            launch("busy", items, "busy")
            assert json.loads(lock.read_text())["sessionId"] == owner_id
        finally:
            owner.kill()
            owner.wait()
    stale = time.time() - 8 * 86400
    os.utime(folder, times=(stale, stale))
    launch("stale-sweep-denied", items, "cancelled", "--lr-smoke-cancel", deny_write=folder)
    assert folder.is_dir()
    rows = launch("stale-lock-virtual-copies", items, "completed", "--lr-smoke-lut", cube)
    for flag in ["cap", "preview"]:
        case = launch("reject-" + flag, [items[0]], "failed", "--lr-smoke-" + flag)[0]
        assert "Full-resolution" in case["error"], case
    for include in [False, True]:
        flags = ["--lr-smoke-sync"] + (["--lr-smoke-exposure"] if include else [])
        results = launch("sync-" + str(include), items, "completed", *flags)
        bodies = [json.loads((recipes / rr["recipeKey"] / (rr["revision"] + ".json")).read_text())["frameEdit"]["params"] for rr in results]
        assert bodies[0]["printBrightnessStops"] == bodies[1]["printBrightnessStops"] == 0.5
        assert bodies[1]["exposureCompensationEV"] == int(include)
    assert [r["itemId"] for r in rows] == [i["itemId"] for i in items]
    assert lock.read_bytes() == b""
    assert not list((lock.parent / "sessions").iterdir())
    r, item = rows[0], items[0].copy()
    tiff = Path(r["outputPath"])
    def check(action):
        subprocess.run([witness, action, tiff], check=True)
    check("read")
    directory = recipes / item["recipeKey"]
    revision = directory / (r["revision"] + ".json")
    original = revision.read_bytes()
    envelope = json.loads(original)
    assert (directory / ((directory / "latest").read_text() + ".json")).is_file()
    assert envelope["frameEdit"]["filmEdge"]["active"] and envelope["frameEdit"]["dateBack"]["active"]
    asset = envelope["assets"][0]
    lut = directory / asset["path"]
    assert hashlib.sha256(lut.read_bytes()).hexdigest() == asset["sha256"]
    check("mark")
    item.update(revision=r["revision"], existingTiffPath=str(tiff), defaultWriteMode="overwrite", newTiffPath=str(work / "new.tif"))
    child = launch("overwrite", [item], "completed", "--lr-smoke-restore-mode", mode="re_edit")[0]
    assert child["writeMode"] == "overwrite" and child["outputPath"] == str(tiff)
    check("read-mark")
    assert revision.read_bytes() == original
    assert json.loads((directory / (child["revision"] + ".json")).read_text())["parentRevision"] == r["revision"]
    pointer = directory / "latest"
    pointer.unlink()
    pointer.mkdir()  # rename(2) cannot replace this directory with a regular file.
    warned = launch("overwrite-latest-warning", [item], "completed", mode="re_edit")[0]
    assert warned["status"] == "saved" and "latest pointer" in warned["warning"] and warned["outputPath"] == str(tiff)
    assert (directory / (warned["revision"] + ".json")).is_file() and not list(directory.glob(".*.latest"))
    check("read-mark")
    new_warned = launch("new-version-latest-warning", [dict(item, defaultWriteMode="new_version")], "completed", mode="re_edit")[0]
    assert new_warned["status"] == "saved" and "latest pointer" in new_warned["warning"]
    assert Path(new_warned["outputPath"]).is_file() and (directory / (new_warned["revision"] + ".json")).is_file()
    assert not list(directory.glob(".*.latest"))
    pointer.rmdir()
    for kind in ["layers", "watermark"]:
        before_refusal = tiff.read_bytes()
        refused = launch("refuse-" + kind, [item], "failed", "--lr-smoke-" + kind, mode="re_edit")[0]
        assert "local mask layers or watermarks" in refused["error"] and tiff.read_bytes() == before_refusal
    other_revision = recipes / items[1]["recipeKey"] / (rows[1]["revision"] + ".json")
    other_envelope = json.loads(other_revision.read_text())
    other_envelope["globals"]["rawDecoder"] = "libraw"
    other_revision.write_text(json.dumps(other_envelope))
    mixed = launch("mixed-decoders", [dict(i, revision=row["revision"]) for i, row in zip(items, rows)],
                   "completed", mode="re_edit")
    assert all(row["decoder"] == "system" for row in mixed)
    common = str(work / "same-name.tiff")
    shared = launch("same-new-name", [dict(i, newTiffPath=common) for i in items], "completed")
    assert [Path(x["outputPath"]).name for x in shared] == ["same-name.tiff", "same-name-2.tiff"]
    before = tiff.read_bytes()
    for name, patch, message in [
        ("checksum", {"frameEditSHA256": "0"*64}, "SHA-256"),
        ("newer-schema", {"bridgeSchema": 2}, "Read only"),
        ("newer-frame-edit", {"frameEditSchema": 6, "frameEdit": dict(envelope["frameEdit"], schemaVersion=6)}, "Read only"),
    ]:
        revision.write_text(json.dumps(dict(envelope, **patch)))
        fail = launch(name, [item], "failed", mode="re_edit")[0]
        assert message in fail["error"], fail
    revision.write_bytes(original)
    for key in ["layers", "repairs", "watermarks"]:
        damaged = copy.deepcopy(envelope)
        damaged["frameEdit"][key] = ["malformed"]
        # Swift uses Foundation's sorted-keys numeric encoding for the integrity field.
        revision.write_text(json.dumps(damaged))
        subprocess.run([witness, "rehash", revision], check=True)
        fail = launch("silent-drop-" + key, [item], "failed", mode="re_edit")[0]
        assert "content lost" in fail["error"], fail
    revision.write_bytes(original)
    saved_lut = lut.read_bytes()
    lut.write_bytes(b"damaged")
    fail = launch("damaged-lut", [item], "failed", mode="re_edit")[0]
    assert "LUT SHA-256" in fail["error"]
    lut.write_bytes(saved_lut)
    assert tiff.read_bytes() == before
    # A real TIFF of different dimensions stands in for LrC's registered derivative.
    other = work / "different.tif"
    subprocess.run(["sips", "-s", "format", "tiff", "-Z", "128", tiff, "--out", other], stdout=subprocess.DEVNULL, check=True)
    other_before = other.read_bytes()
    fail = launch("mismatched-dimensions", [dict(item, existingTiffPath=str(other))], "failed", mode="re_edit")[0]
    assert "Dimensions changed" in fail["error"] and other.read_bytes() == other_before
    partial = launch("missing-original", [items[0], dict(items[1], rawPath=str(work / "offline.dng"))], "partial")
    assert partial[0]["outputPath"] != str(tiff) and partial[1]["status"] == "skipped"
    nef = BUILD / "iss030e122639.NEF"
    if not nef.exists():
        url = "https://raw.githubusercontent.com/letmaik/rawpy/5ab750e3044b55549bf2b21ada46df815a016103/test/iss030e122639.NEF"
        data = urllib.request.urlopen(url, timeout=60).read()
        assert hashlib.sha256(data).hexdigest() == "5922721d13f11795557d97fdeb0a60b900086c402bc82a848ff280d15b99ffd4"
        nef.write_bytes(data)
    assert hashlib.sha256(nef.read_bytes()).hexdigest() == "5922721d13f11795557d97fdeb0a60b900086c402bc82a848ff280d15b99ffd4"
    raw = launch("nikon-original", [dict(items[0], rawPath=str(nef))], "completed")[0]
    assert raw["decoder"] == "system"
    subprocess.run([witness, "read", raw["outputPath"]], check=True)
    assert not (support / "com.spektralab.mac").exists()
    assert not (support / "com.spektralab.mac.local").exists()
    assert not list((lock.parent / "sessions").iterdir())
    evidence = BUILD / "evidence"
    evidence.mkdir(exist_ok=True)
    shutil.copyfile(raw["outputPath"], evidence / "nikon-film-edge-date-back.tif")
    shutil.copyfile(recipes / raw["recipeKey"] / (raw["revision"] + ".json"), evidence / "nikon-revision.json")
    shutil.copyfile(work / "nikon-original/result.json", evidence / "nikon-result.json")
    shutil.copyfile(work / "nikon-original/session.json", evidence / "nikon-session.json")
    shutil.copyfile(tiff, evidence / "overwrite-with-xmp.tif")
    print("PASS immutable revisions, ZIP TIFF, XMP, safe refusal, unique placement and isolated home", flush=True)

with tempfile.TemporaryDirectory(prefix="bridge-test-", dir=BUILD) as tmp:
    run_suite(Path(tmp))
