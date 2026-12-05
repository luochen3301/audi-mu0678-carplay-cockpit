"""Link check of a jar's classes against this unit's HMI image (rom.classes).

usage: python check_refs.py <rom.classes> <dir with the jar's .class files> [--extra <dir> ...]

For every .class file under the jar dir:
  - its superclass and interfaces exist (in the jar, an --extra dir, or the HMI image);
  - every field/method it references (Fieldref/Methodref/InterfaceMethodref)
    resolves with the same name and descriptor, searching the owning class and
    its superclasses / interfaces wherever they live (jar, extra, HMI image).
Classes that exist both in the jar and in the HMI image ("overrides") are listed;
the jar wins on the HMI's boot class path, so each must also pass
check_override.py. Classes found nowhere are listed separately: java/* and
javax/* ones belong to the JRE image, anything else is a failure.
Exit status 0 only if nothing outside the JRE is unresolved.
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from romimg import RomImage  # noqa: E402
from members import RomClass, class_members  # noqa: E402


def load_dir(root):
    out = {}
    for dp, _, fs in os.walk(root):
        for f in fs:
            if f.endswith(".class"):
                c = class_members(os.path.join(dp, f))
                out[c["name"]] = c
    return out


def main():
    args = sys.argv[1:]
    img = RomImage(args[0])
    jar = load_dir(args[1])
    extra = {}
    i = 2
    while i < len(args):
        if args[i] == "--extra":
            extra.update(load_dir(args[i + 1]))
            i += 2
        else:
            sys.exit("bad argument " + args[i])
    rom_cache = {}

    def rom(name):
        if name not in rom_cache:
            rom_cache[name] = RomClass(img, name) if name in img.classes else None
        return rom_cache[name]

    def shape(name):
        """(super, interfaces, fields, methods, where) or None"""
        for where, pool in (("jar", jar), ("extra", extra)):
            if name in pool:
                c = pool[name]
                return c["super"], c["interfaces"], [(a, b) for a, b, _ in c["fields"]], \
                    [(a, b) for a, b, _ in c["methods"]], where
        r = rom(name)
        if r is not None:
            return r.super, r.interfaces, [(a, b) for a, b, _ in r.fields], \
                [(a, b) for a, b, _ in r.methods], "hmi"
        return None

    missing_classes = {}

    def find(cls, kind, name, sig, seen=None):
        seen = seen if seen is not None else set()
        if not cls or cls in seen:
            return None
        seen.add(cls)
        s = shape(cls)
        if s is None:
            missing_classes[cls] = missing_classes.get(cls, 0) + 1
            return "absent"
        sup, itfs, fields, methods, where = s
        if (name, sig) in (fields if kind == "field" else methods):
            return where + ":" + cls
        for nxt in [sup] + list(itfs):
            r = find(nxt, kind, name, sig, seen)
            if r and r != "absent":
                return r
        # array clone() and friends resolve on java/lang/Object
        return "absent" if cls.startswith("java/") or cls.startswith("javax/") else None

    overrides = sorted(n for n in jar if n in img.classes)
    fails = []
    jre = {}
    nrefs = 0
    for n, c in sorted(jar.items()):
        for dep in [c["super"]] + c["interfaces"]:
            if dep and shape(dep) is None:
                (jre if dep.startswith(("java/", "javax/")) else {}).setdefault(dep, 0)
                if not dep.startswith(("java/", "javax/")):
                    fails.append("%s: superclass/interface %s not found" % (n, dep))
        for kind, owner, name, sig in c["refs"]:
            nrefs += 1
            if owner.startswith("["):
                continue
            k = "field" if kind == "field" else "method"
            r = find(owner, k, name, sig)
            if r and r != "absent":
                continue
            if owner.startswith(("java/", "javax/")) and shape(owner) is None:
                jre[owner + "." + name + sig] = jre.get(owner + "." + name + sig, 0) + 1
                continue
            fails.append("%s -> %s %s.%s %s" % (n, k, owner, name, sig))

    print("jar classes:            %d" % len(jar))
    print("member references:      %d" % nrefs)
    print("classes also in HMI:    %d %s" % (len(overrides), overrides[:20]))
    print("JRE refs not in image:  %d (classes not in lsd.jxe, not checked)" % len(jre))
    for k in sorted(jre)[:15]:
        print("    jre " + k)
    print("unresolved (non-JRE):   %d" % len(fails))
    for f in fails[:60]:
        print("    FAIL " + f)
    print("ALL RESOLVED" if not fails else "UNRESOLVED REFERENCES")
    return 0 if not fails else 1


if __name__ == "__main__":
    sys.exit(main())
