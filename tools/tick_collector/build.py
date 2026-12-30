"""把 .mq5 转成 C++，与 mt5_shim.hpp 一起编译成可运行的程序。只做语法层面的替换，不改逻辑。"""
import os, re, subprocess

HERE = os.path.dirname(os.path.abspath(__file__))
SCRIPT = os.path.join(HERE, "..", "..", "MQL5", "Scripts", "SMC_TickCollector", "SMC_TickCollector.mq5")


def to_cpp(src):
    src = re.sub(r"^#property.*$", "", src, flags=re.M)
    src = re.sub(r"D'([^']*)'", r'dt("\1")', src)
    src = re.sub(r"^input\s+(\w+)\s+(\w+)\s*=\s*([^;]+);", r'static \1 \2 = inp("\2", \3);', src, flags=re.M)
    src = re.sub(r"\b(\w+)\s*&\s*(\w+)\[\]", r"Arr<\1> &\2", src)                  # 引用形式的数组参数
    src = re.sub(r"^(\s*)(\w+)\s+((?:\w+\[\]\s*,\s*)*\w+\[\])\s*;", lambda m: f"{m[1]}Arr<{m[2]}> {m[3].replace('[]', '')};", src, flags=re.M)
    return '#include "mt5_shim.hpp"\n' + src + '\nint main() { OnStart(); printf("SLEPT %lld\\n", W().slept); }\n'


def build(out_dir):
    with open(SCRIPT, encoding="utf-8-sig") as f:
        cpp = to_cpp(f.read())
    path, exe = os.path.join(out_dir, "script.cpp"), os.path.join(out_dir, "script")
    with open(path, "w", encoding="utf-8") as f:
        f.write(cpp)
    subprocess.run(["g++", "-std=c++17", "-O1", "-Wall", "-Wno-unused-function", "-Wno-format-security", "-I", HERE, path, "-o", exe, "-lcrypto"], check=True)
    return exe
