#!/usr/bin/env python3
"""将 SC130GS 寄存器表转换为上电 ROM 和中文对照表，--check 只检查差异。"""

from __future__ import annotations

import argparse
import pathlib
import sys

ROOT = pathlib.Path(__file__).resolve().parents[1]
CSV_PATH = ROOT / "sw" / "sc130gs_init.csv"
RTL_PATH = ROOT / "rtl" / "generated" / "sc130gs_init_rom.v"
DOC_PATH = ROOT / "docs" / "04_sensor_config.md"


def parse_csv(path: pathlib.Path) -> list[dict]:
    """保留访问顺序，按字段位宽校验；末列备注可以含逗号。"""
    entries: list[dict] = []
    for lineno, raw in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        fields = [f.strip() for f in line.split(",", 4)]
        if len(fields) < 4:
            raise SystemExit(f"{path}:{lineno}: expected op,addr,data,delay_ms[,comment]")
        op = fields[0].lower()
        if op not in ("w", "r", "d"):
            raise SystemExit(f"{path}:{lineno}: unknown op '{fields[0]}'")
        addr = int(fields[1], 0) if op != "d" else 0
        data = int(fields[2], 0) if op != "d" else 0
        delay = int(fields[3], 0)
        comment = fields[4] if len(fields) > 4 else ""
        if op != "d" and not (0 <= addr <= 0xFFFF):
            raise SystemExit(f"{path}:{lineno}: address out of range")
        if not (0 <= data <= 0xFF):
            raise SystemExit(f"{path}:{lineno}: data out of range")
        if not (0 <= delay <= 0xFF):
            raise SystemExit(f"{path}:{lineno}: delay out of range (0..255 ms)")
        entries.append(
            dict(op=op, addr=addr, data=data, delay=delay, comment=comment, line=lineno)
        )
    if not entries:
        raise SystemExit(f"{path}: no entries")
    return entries


def gen_rtl(entries: list[dict]) -> str:
    """生成组合 ROM，仅在最后一条记录置位结束标志。"""
    lines = [
        "//=============================================================================",
        "// 自动生成，请勿手工修改。",
        "// 来源： sw/sc130gs_init.csv",
        "// 命令： python sw/gen_init_rom.py",
        "//",
        "// SC130GS 上电配置序列。",
        "// 位域从高到低： {last, rd, delay_ms[7:0], data[7:0], addr[15:0]}",
        "//=============================================================================",
        "`timescale 1ns / 1ps",
        "`default_nettype none",
        "",
        "module sc130gs_init_rom (",
        "    input  wire [15:0] index,",
        "    output reg  [33:0] entry",
        ");",
        "",
        "    always @(*) begin",
        "        case (index)",
    ]
    for i, e in enumerate(entries):
        last = "1'b1" if i == len(entries) - 1 else "1'b0"
        rd = "1'b1" if e["op"] == "r" else "1'b0"
        note = {"r": "// 读", "w": "// 写", "d": "// 写零占位"}[e["op"]]
        if e["delay"]:
            note += f" 延时 {e['delay']} ms"
        if e["comment"]:
            note += f"  [{e['comment']}]"
        value = (
            f"{{ {last}, {rd}, 8'd{e['delay']}, "
            f"8'h{e['data']:02X}, 16'h{e['addr']:04X} }}"
        )
        lines.append(f"            16'd{i:<3d}: entry = {value}; {note}")
    lines += [
        "            default: entry = 34'h0;",
        "        endcase",
        "    end",
        "",
        "endmodule",
        "",
        "`default_nettype wire",
        "",
    ]
    return "\n".join(lines)


def gen_doc(entries: list[dict]) -> str:
    out = [
        "# SC130GS 上电配置表",
        "",
        "<!-- 由 sw/gen_init_rom.py 根据 sw/sc130gs_init.csv 生成 -->",
        "",
        "| 序号 | 操作 | 地址 | 写入值 | 延时 (ms) | 说明 |",
        "|---|----|------|------|-----------|---------|",
    ]
    for i, e in enumerate(entries):
        addr = f"0x{e['addr']:04X}" if e["op"] != "d" else "-"
        data = f"0x{e['data']:02X}" if e["op"] == "w" else "-"
        out.append(
            f"| {i} | {e['op']} | {addr} | {data} | {e['delay']} | {e['comment']} |"
        )
    out += [
        "",
        "本工程使用 27 MHz 晶振、四通道 MIPI（每通道 990 Mb/s）、1280×1024 RAW10。",
        "",
        "操作：w 写入，r 回读，d 为延时占位（现有 ROM 无单独等待位，实际先向 0x0000 写零再延时）。修改 `sw/sc130gs_init.csv` 后运行 `python sw/gen_init_rom.py`。",
        "",
    ]
    return "\n".join(out)


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--check", action="store_true", help="verify files are up to date")
    args = ap.parse_args()

    entries = parse_csv(CSV_PATH)
    rtl = gen_rtl(entries)
    doc = gen_doc(entries)

    stale = []
    for path, content in ((RTL_PATH, rtl), (DOC_PATH, doc)):
        path.parent.mkdir(parents=True, exist_ok=True)
        if path.exists() and path.read_text(encoding="utf-8") == content:
            continue
        stale.append(path)
        if not args.check:
            path.write_text(content, encoding="utf-8", newline="\n")

    if args.check and stale:
        for p in stale:
            print(f"out of date: {p.relative_to(ROOT)}")
        return 1

    print(f"{len(entries)} entries -> rtl/generated/sc130gs_init_rom.v, docs/04_sensor_config.md")
    return 0


if __name__ == "__main__":
    sys.exit(main())
