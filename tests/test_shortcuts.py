"""Exercise installer wiring and receipt recovery in the test runner's private HOME."""
import datetime
import importlib.util
import json
import os
from pathlib import Path
import plistlib
import subprocess

installer = Path("scripts/install_plugin.sh")
home = Path(os.environ["HOME"])
fixture = home / "shortcuts.plist"
assert os.environ["SPK_SHORTCUT_TEST"] and home.parent.name.startswith("spk-lr-contract-")
prefs = home / "Library/Application Support/SpektraLRBridge/shortcuts/bridge-menu-receipt.json"
dest = home / "Library/Application Support/Adobe/Lightroom/Modules/SpektraLRBridge.lrplugin"
menu = "   Open in Spectral Film Bridge..."
key = "NSUserKeyEquivalents"
siblings = {"菜单 一": "@z", "Second": "~q", "Integer": 7, "Boolean": False, "Data": b"abc",
            "Date": datetime.datetime(2020, 1, 2)}
root = {key: siblings, "Other": True}


def seed(mapping):
    fixture.write_bytes(plistlib.dumps(mapping))


def check(mapping):
    actual = plistlib.loads(fixture.read_bytes())
    assert plistlib.dumps(actual) == plistlib.dumps(mapping), actual


def run(*args, code=0, path=fixture):
    proc = subprocess.run([installer, *args], env=dict(os.environ, SPK_SHORTCUT_FIXTURE=str(path)),
                          capture_output=True, text=True)
    assert proc.returncode == code, (args, proc.returncode, proc.stdout, proc.stderr)


seed(root)
isolated_env = dict(os.environ)
isolated_env.pop("SPK_SHORTCUT_FIXTURE", None)
blocked = subprocess.run(["python3", "scripts/plugin_shortcuts.py", "remove", ""],
                         env=isolated_env, capture_output=True, text=True)
assert blocked.returncode == 1 and "Production preferences blocked" in blocked.stderr
assert not prefs.exists()
for args in [[], ["--check"], ["--link"], ["--with-shortcuts", "--dry-run"],
             ["--remove-shortcuts", "--dry-run"], ["--uninstall"]]:
    run(*args, path="/invalid-fixture-access")
    check(root)
    assert not prefs.exists()
for args in [["--check", "--with-shortcuts"], ["--check", "--remove-shortcuts"],
             ["--uninstall", "--with-shortcuts"], ["--check", "--shortcut", "@x"],
             ["--copy", "--link", "--with-shortcuts"], ["--force", "--remove-shortcuts"],
             ["--with-shortcuts", "--remove-shortcuts"], ["--remove-shortcuts"] * 2,
             ["--with-shortcuts"] * 2, ["--shortcut", "@x"], ["--with-shortcuts", "--shortcut"],
             ["--with-shortcuts", "--shortcut", "@x", "--shortcut", "@x"]]:
    for prefix in [[], ["--dry-run"]]:
        run(*prefix, *args, code=2)
for bad in ["", "s", "^S", "~ x", "@@a", "~f1", "^s\n", "@é", "$--"]:
    run("--with-shortcuts", "--shortcut", bad, code=2)
assert not prefs.exists() and not dest.exists()
dest.mkdir(parents=True)
(dest / "foreign").touch()
run("--with-shortcuts", code=1)
assert not prefs.exists() and (dest / "foreign").exists()
(dest / "foreign").unlink()
dest.rmdir()
run("--with-shortcuts")
check(dict(root, **{key: dict(siblings, **{menu: "$@y"})}))
stamp = prefs.stat().st_mtime_ns
run("--with-shortcuts")
assert prefs.stat().st_mtime_ns == stamp
run("--link", "--with-shortcuts", "--shortcut", "@^k")
assert dest.is_symlink()
check(dict(root, **{key: dict(siblings, **{menu: "^@k"})}))
run("--uninstall")
run("--remove-shortcuts")
run("--remove-shortcuts")
assert not dest.exists()
check(root)
seed({"Other": True})
run("--with-shortcuts")
run("--uninstall", "--remove-shortcuts")
check({"Other": True})
for value in ["@j", "$@y", 42]:
    seed({key: {menu: value}})
    run("--with-shortcuts", code=0 if value == "$@y" else 1)
    run("--remove-shortcuts", code=1)
    check({key: {menu: value}})
seed(root)
run("--with-shortcuts")
run("--copy", "--remove-shortcuts")
assert dest.is_dir() and not dest.is_symlink()
check(root)
run("--with-shortcuts")
seed({key: {menu: "@w"}})
run("--remove-shortcuts", code=1)
check({key: {menu: "@w"}})
seed({key: 12})
run("--remove-shortcuts", code=1)
run("--remove-shortcuts", path="/invalid-path", code=1)
fixture.unlink()
fixture.symlink_to(home / "other.plist")
run("--remove-shortcuts", code=1)
fixture.unlink()
spec = importlib.util.spec_from_file_location("shortcuts", "scripts/plugin_shortcuts.py")
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)
backend = module.Fixture(fixture)
seed(root)
prefs.unlink()
old_write = backend.write
def fail_sync(value):
    raise OSError("simulated sync failure")
backend.write = fail_sync
try:
    module.change(backend, prefs, "@a")
except OSError:
    assert "intent" in json.loads(prefs.read_text())
else:
    raise AssertionError("sync failure went undetected")
backend.write = old_write
module.change(backend, prefs, "@a")
prefs.write_text(json.dumps({"intent": [None, "@a"]}))
module.change(backend, prefs, "@a")
assert json.loads(prefs.read_text()) == {"owned": "@a"}
def concurrent(value):
    old_write(dict(value, Concurrent=b"preserved"))
backend.write = concurrent
try:
    module.change(backend, prefs, None)
except OSError:
    assert backend.read()["Concurrent"] == b"preserved"
else:
    raise AssertionError("concurrent writer went undetected")
# Recover an older installation, then remove only a registration we created.
apps = home / "shortcut-apps.plist"
legacy = "Open in Spectral Film Simulation..."
previous = "   " + legacy
original_apps = {"Other": 3, module.APPS: ["NSGlobalDomain", "com.example.Other"]}
apps.write_bytes(plistlib.dumps(original_apps))
prefs.unlink()
prefs.with_name("registration.json").unlink(missing_ok=True)
prefs.with_name("receipt.json").write_text(json.dumps({"owned": "@e"}))
prefs.with_name("menu-receipt.json").write_text(json.dumps({"owned": "@k"}))
seed({key: {legacy: "@e", previous: "@k"}})
run("--with-shortcuts")
check({key: {menu: "$@y"}})
assert plistlib.loads(apps.read_bytes())[module.APPS] == original_apps[module.APPS] + [module.DOMAIN]
run("--remove-shortcuts")
check({})
assert plistlib.loads(apps.read_bytes()) == original_apps
# A pre-existing registration and a user's unclaimed legacy title survive removal.
seed({key: {legacy: "@w", previous: "@a"}})
preexisting = {module.APPS: [module.DOMAIN]}
apps.write_bytes(plistlib.dumps(preexisting))
run("--with-shortcuts")
run("--remove-shortcuts")
check({key: {legacy: "@w", previous: "@a"}})
assert plistlib.loads(apps.read_bytes()) == preexisting
apps.write_bytes(plistlib.dumps(original_apps))
run("--with-shortcuts")
run("--remove-shortcuts")
assert module.DOMAIN in plistlib.loads(apps.read_bytes())[module.APPS]
apps.unlink()
apps.symlink_to(home / "other.plist")
run("--with-shortcuts", code=1)
print("Shortcut fixtures passed (type fidelity, syntax, conflicts, interruption and concurrent edits)")
