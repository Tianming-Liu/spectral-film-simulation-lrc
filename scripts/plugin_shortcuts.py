"""Manage the Lightroom menu binding selected by the installer (default: Shift + Command + Y, $@y)."""
import ctypes as ct
import fcntl
import json
import os
from pathlib import Path
import plistlib
import pwd
import sys
import tempfile

LEGACY_MENU = "Open in Spectral Film Simulation..."
PREVIOUS_MENU = "   " + LEGACY_MENU
MENU = "   Open in Spectral Film Bridge..."
APPS = "com.apple.custommenu.apps"
ACCESS = "com.apple.universalaccess"
KEY = "NSUserKeyEquivalents"
DOMAIN = "com.adobe.LightroomClassicCC7"


def atomic(path, data):
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as stream:
        temp = Path(stream.name)
        try:
            stream.write(data)
            stream.flush()
            os.fsync(stream.fileno())
            os.replace(temp, path)
        finally:
            temp.unlink(missing_ok=True)


class Fixture:
    def __init__(self, path, menu=MENU):
        self.menu = menu
        self.path = path

    def read(self):
        root = plistlib.loads(self.path.read_bytes()) if self.path.exists() else {}
        value = root.get(KEY, {})
        if not isinstance(value, dict):
            raise ValueError("NSUserKeyEquivalents must be a dictionary")
        return value

    def current(self, snapshot):
        return snapshot.get(self.menu)

    def changed(self, snapshot, target):
        result = snapshot.copy()
        if target is None:
            result.pop(self.menu, None)
        else:
            result[self.menu] = target
        return result

    def equal(self, left, right):
        return plistlib.dumps(left) == plistlib.dumps(right)

    def write(self, value):
        root = plistlib.loads(self.path.read_bytes()) if self.path.exists() else {}
        if value:
            root[KEY] = value
        else:
            root.pop(KEY, None)
        atomic(self.path, plistlib.dumps(root))


class Preferences:
    """Retain native snapshots for the short lifetime of the installer process."""
    def __init__(self, menu=MENU, domain=DOMAIN, key=KEY):
        cf = ct.CDLL("/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation")
        ptr, index, flag = ct.c_void_p, ct.c_long, ct.c_ubyte
        def bind(name, result, *args):
            fn = getattr(cf, name)
            fn.argtypes, fn.restype = args, result
            return fn
        self.bind = bind
        self.cf = cf
        string = bind("CFStringCreateWithCString", ptr, ptr, ct.c_char_p, ct.c_uint32)
        self.string = lambda s: string(None, s.encode(), 0x08000100)
        self.text = bind("CFStringGetCString", flag, ptr, ct.c_void_p, index, ct.c_uint32)
        self.length = bind("CFStringGetLength", index, ptr)
        self.domain = self.string(domain)
        self.scope = (self.domain, ptr.in_dll(cf, "kCFPreferencesCurrentUser"),
                      ptr.in_dll(cf, "kCFPreferencesAnyHost"))
        self.key, self.menu = self.string(key), self.string(menu)
        self.sync = bind("CFPreferencesSynchronize", flag, ptr, ptr, ptr)
        self.copy = bind("CFPreferencesCopyValue", ptr, ptr, ptr, ptr, ptr)
        self.set_value = bind("CFPreferencesSetValue", None, ptr, ptr, ptr, ptr, ptr)
        self.type_id = bind("CFGetTypeID", ct.c_ulong, ptr)
        self.dictionary = bind("CFDictionaryGetTypeID", ct.c_ulong)()
        self.string_type = bind("CFStringGetTypeID", ct.c_ulong)()
        self.mutable = bind("CFDictionaryCreateMutableCopy", ptr, ptr, index, ptr)
        create = bind("CFDictionaryCreateMutable", ptr, ptr, index, ptr, ptr)
        self.empty = create(None, 0, ct.addressof(ct.c_char.in_dll(cf, "kCFTypeDictionaryKeyCallBacks")),
                            ct.addressof(ct.c_char.in_dll(cf, "kCFTypeDictionaryValueCallBacks")))
        self.get = bind("CFDictionaryGetValue", ptr, ptr, ptr)
        self.put = bind("CFDictionarySetValue", None, ptr, ptr, ptr)
        self.drop = bind("CFDictionaryRemoveValue", None, ptr, ptr)
        self.count = bind("CFDictionaryGetCount", index, ptr)
        self.equal = bind("CFEqual", flag, ptr, ptr)

    def synchronize(self):
        if not self.sync(*self.scope):
            raise OSError("CFPreferencesSynchronize failed")

    def read(self):
        self.synchronize()
        value = self.copy(self.key, *self.scope) or self.empty
        if self.type_id(value) != self.dictionary:
            raise ValueError("NSUserKeyEquivalents must be a dictionary")
        return value

    def current(self, snapshot):
        value = self.get(snapshot, self.menu)
        if not value:
            return None
        if self.type_id(value) != self.string_type:
            raise ValueError("Menu binding is occupied by a non-string value")
        buf = ct.create_string_buffer(4 * self.length(value) + 1)
        if not self.text(value, buf, len(buf), 0x08000100):
            raise ValueError("Cannot decode shortcut")
        decoded = buf.value.decode()
        if len(decoded.encode("utf-16-le")) // 2 != self.length(value):
            raise ValueError("Menu binding contains embedded null characters")
        return decoded

    def changed(self, snapshot, target):
        result = self.mutable(None, 0, snapshot)
        if target is None:
            self.drop(result, self.menu)
        else:
            self.put(result, self.menu, self.string(target))
        return result

    def write(self, value):
        self.set_value(self.key, value if self.count(value) else None, *self.scope)
        self.synchronize()


class FixtureRegistry(Fixture):
    def read(self):
        root = plistlib.loads(self.path.read_bytes()) if self.path.exists() else {}
        apps = root.get(APPS, [])
        if not isinstance(apps, list):
            raise ValueError("Invalid shortcut application list")
        return apps

    def current(self, snapshot):
        return True if DOMAIN in snapshot else None

    def changed(self, snapshot, target):
        apps = snapshot.copy()
        if target:
            apps.append(DOMAIN)
        else:
            apps.remove(DOMAIN)
        return apps

    def write(self, value):
        root = plistlib.loads(self.path.read_bytes()) if self.path.exists() else {}
        root[APPS] = value
        atomic(self.path, plistlib.dumps(root))


class Registry(Preferences):
    def __init__(self):
        super().__init__(DOMAIN, ACCESS, APPS)
        ptr, index = ct.c_void_p, ct.c_long
        callbacks = ct.addressof(ct.c_char.in_dll(self.cf, "kCFTypeArrayCallBacks"))
        self.empty = self.bind("CFArrayCreateMutable", ptr, ptr, index, ptr)(None, 0, callbacks)
        self.array_type = self.bind("CFArrayGetTypeID", ct.c_ulong)()
        self.count = self.bind("CFArrayGetCount", index, ptr)
        self.at = self.bind("CFArrayGetValueAtIndex", ptr, ptr, index)
        self.mutable = self.bind("CFArrayCreateMutableCopy", ptr, ptr, index, ptr)
        self.append = self.bind("CFArrayAppendValue", None, ptr, ptr)
        self.remove = self.bind("CFArrayRemoveValueAtIndex", None, ptr, index)

    def read(self):
        self.synchronize()
        apps = self.copy(self.key, *self.scope) or self.empty
        if self.type_id(apps) != self.array_type:
            raise ValueError("Invalid shortcut application list")
        return apps

    def position(self, apps):
        return next((i for i in range(self.count(apps))
                     if self.equal(self.at(apps, i), self.menu)), None)

    def current(self, snapshot):
        return True if self.position(snapshot) is not None else None

    def changed(self, snapshot, target):
        apps = self.mutable(None, 0, snapshot)
        if target:
            self.append(apps, self.menu)
        else:
            self.remove(apps, self.position(apps))
        return apps


def change(backend, receipt, target):
    def save(state):
        atomic(receipt, json.dumps(state).encode())
    state = json.loads(receipt.read_text()) if receipt.exists() else {}
    for _ in range(4):
        before = backend.read()
        current = backend.current(before)
        if "intent" in state:
            old, new = state["intent"]
            if current == new:
                state = {"owned": new}
            elif current == old:
                state.pop("intent")
            else:
                raise ValueError(f"Interrupted change conflicts with binding {current!r}")
            save(state)
        owned = state.get("owned")
        if owned != current:
            if target == current and owned is None:
                return
            raise ValueError(f"Menu binding has changed or is unclaimed: {current!r}")
        if current == target:
            return
        after = backend.changed(before, target)
        if not backend.equal(before, backend.read()):
            continue
        save(dict(state, intent=[current, target]))
        if not backend.equal(before, backend.read()):
            save(state)
            continue
        backend.write(after)
        if not backend.equal(after, backend.read()):
            raise OSError("Shortcut verification failed after a concurrent edit")
        save({"owned": target})
        return
    raise OSError("Concurrent shortcut edits, retry after closing the shortcut editor")


def main():
    real = Path(pwd.getpwuid(os.getuid()).pw_dir).resolve()
    home = Path(os.environ["HOME"])
    fixture = os.environ.get("SPK_SHORTCUT_FIXTURE")
    if fixture is not None:
        path = Path(fixture)
        if (home == real or home != home.resolve() or path != home / "shortcuts.plist"
                or path != path.resolve() or home.parent.parent != Path("/private/tmp")
                or not home.parent.name.startswith("spk-lr-contract-")
                or home.parent.stat().st_uid != os.getuid() or home.parent.stat().st_mode & 0o077):
            raise ValueError("Unsafe fixture HOME or path")
        registry_path = home / "shortcut-apps.plist"
        if registry_path != registry_path.resolve():
            raise ValueError("Unsafe registry fixture path")
        backend = Fixture(path)
        legacy = Fixture(path, LEGACY_MENU)
        previous = Fixture(path, PREVIOUS_MENU)
        registry = FixtureRegistry(registry_path)
        has_bindings = lambda: bool(backend.read())
    else:
        if home.resolve() != real or "SPK_SHORTCUT_TEST" in os.environ:
            raise ValueError("Production preferences blocked in test environment")
        backend = Preferences()
        legacy = Preferences(LEGACY_MENU)
        previous = Preferences(PREVIOUS_MENU)
        registry = Registry()
        has_bindings = lambda: bool(backend.count(backend.read()))
    support = home / "Library/Application Support/SpektraLRBridge/shortcuts"
    if support.resolve() != support:
        raise ValueError("Unsafe shortcut receipt path")
    support.mkdir(mode=0o700, parents=True, exist_ok=True)
    with (support / "install.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        target = sys.argv[2] if sys.argv[1] == "set" else None
        change(backend, support / "bridge-menu-receipt.json", target)
        for old_backend, name in ((legacy, "receipt.json"), (previous, "menu-receipt.json")):
            old = support / name
            if old.exists():
                state = json.loads(old.read_text())
                if state.get("owned") or "intent" in state:
                    change(old_backend, old, None)
        registration = support / "registration.json"
        if target:
            change(registry, registration, True)
        elif registration.exists():
            if has_bindings():
                # Other shortcuts now depend on this listing. Relinquish ownership.
                registration.unlink()
            else:
                state = json.loads(registration.read_text())
                if state.get("owned") or "intent" in state:
                    change(registry, registration, None)


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, KeyError) as error:
        sys.exit(f"Shortcut action failed: {error}")
