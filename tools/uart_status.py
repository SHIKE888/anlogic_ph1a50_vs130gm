"""解析开发板 115200 8N1 状态行，统计采集帧率、扫描频率和不完整帧数。

字段由 rtl/board/status_line.v 定义。CK 为 kHz，WC 为行字节数；
LS 高四位是对齐状态、低四位是字节活动。WN、HN、LV 分别为帧行统计、
DMA 状态与芯片编号。HD 和 AE 为寄存器回读，SS 和 DP 为链路及延迟状态。
DR 和 VF 是回绕计数器与状态位的组合，不能直接对整个字段做普通减法。
"""
import argparse
import time

import serial

FIELDS = ("CK", "WC", "LS", "WN", "HN", "LV", "SS", "DP", "HD", "AE", "VF", "DR")

EXPECT_CK_KHZ = 123_750       # 每通道 990 Mb/s，每个字节时钟传输八位
EXPECT_WC = 1600              # 1280 个 RAW10 像素


def parse(line):
    out = {}
    for name in FIELDS:
        i = line.find(name + "=")
        if i < 0:
            continue
        j = i + len(name) + 1
        k = j
        while k < len(line) and line[k] in "0123456789ABCDEFabcdef":
            k += 1
        if k > j:
            out[name] = int(line[j:k], 16)
    return out


def report(v):
    if "CK" in v:
        print("recovered clock : %d kHz -> %.1f Mb/s per lane%s"
              % (v["CK"], v["CK"] * 8 / 1000.0,
                 "" if abs(v["CK"] - EXPECT_CK_KHZ) <= 10 else
                 "   (expected %d kHz for 990 Mb/s)" % EXPECT_CK_KHZ))
    if "WC" in v:
        print("line packet WC  : %d bytes = %d pixels%s"
              % (v["WC"], v["WC"] * 8 // 10,
                 "" if v["WC"] == EXPECT_WC else "   (expected %d)" % EXPECT_WC))
    if "LS" in v:
        x = v["LS"]
        mask = (x >> 4) & 0xF
        act = x & 0xF
        print("lane sync mask  : %s   (%d of 4 lanes aligned)"
              % (format(mask, "04b"), bin(mask).count("1")))
        print("captured byte   : %s   (%d of 4 lanes produce changing bytes)"
              % (format(act, "04b"), bin(act).count("1")))
    if "WN" in v:
        print("previous lines  : %d" % (v["WN"] & 2047))
    if "LV" in v:
        print("sensor ID       : %04X" % v["LV"])
    if "SS" in v:
        s = v["SS"]
        print("status bits     : clk=%d table_done=%d id_ok=%d pdn_n=%d data_act=0x%X"
              % ((s >> 7) & 1, (s >> 6) & 1, (s >> 5) & 1, (s >> 4) & 1, s & 0xF))
        if not ((s >> 7) & 1):
            print("                  no clock on the MIPI clock lane: the sensor is "
                  "not streaming (master mode off, or untriggered in slave mode)")
    if "DP" in v:
        d = v["DP"]
        done = (d >> 15) & 1
        print("delay sweep     : %s, tap %d, last 500 ms: %d complete frames"
              % ("done" if done else "scanning", d & 63, (d >> 6) & 255))
    if "HD" in v:
        h = v["HD"]
        print("I2C read-backs  : %02X %02X %02X %02X"
              % ((h >> 24) & 0xFF, (h >> 16) & 0xFF, (h >> 8) & 0xFF, h & 0xFF))
        if ((h >> 24) & 0xFF) == 0x0A:
            print("                  0x3031 = 0x0A RAW10, as the table asks")
    if "AE" in v:
        a = v["AE"]
        print("sensor AEC/AGC  : 3E03=%02X exposure=%04X gain=%04X (register codes)"
              % (a >> 32, (a >> 16) & 65535, a & 65535))
    if "VF" in v:
        print("display scans   : %d (mod 65536)" % (v["VF"] & 65535))
    if "DR" in v:
        d = v["DR"]
        print("DDR3 DMA        : phy=%d frame=%d enabled=%d axi_err=%d overflow=%d underflow=%d frames(mod 1024)=%d"
              % tuple([(d >> i) & 1 for i in range(15, 9, -1)] + [d & 1023]))
    return 0


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--port", default="COM36")
    ap.add_argument("--baud", type=int, default=115200)
    ap.add_argument("--seconds", type=float, default=6.0)
    args = ap.parse_args()

    try:
        sp = serial.Serial(args.port, args.baud, timeout=0.05)
    except serial.SerialException as exc:
        print("cannot open %s: %s" % (args.port, exc))
        return 1

    with sp:
        sp.reset_input_buffer()
        end = time.monotonic() + args.seconds
        samples = []
        while time.monotonic() < end:
            line = sp.readline().decode("ascii", errors="ignore").strip()
            if line.startswith("CK=") and " DR=" in line and len(line.split(" DR=")[-1]) == 4:
                values = parse(line)
                if {"DR", "WC", "WN", "DP", "AE"} <= values.keys():
                    samples.append((time.monotonic(), values, line))
    if not samples:
        print("no complete status line")
        return 1
    print("raw: " + samples[-1][2])
    report(samples[-1][1])
    faults = [line for _, v, line in samples if v["DR"] >> 10 != 0x38 or
              v["WC"] != EXPECT_WC or v["WN"] & 2047 != 1024]
    bad = len(faults)
    for line in faults[:5]:
        print("unexpected: " + line)
    counts = [(v["DP"] >> 6) & 255 for _, v, _ in samples]
    gains = [v["AE"] & 65535 for _, v, _ in samples]
    print(f"reports={len(samples)} bad DMA/WC/lines={bad} frames/500ms={min(counts)}..{max(counts)} gain={min(gains):04X}..{max(gains):04X}")
    # 约 241 帧/秒时，十位计数器约 4.25 秒回绕一次，间隔过大时不推断帧率。
    pairs = list(zip(samples, samples[1:]))
    if not pairs or any(b[0] - a[0] >= 4 for a, b in pairs):
        print("rate unavailable: insufficient reports or possible counter wrap ambiguity")
        return 1
    seconds = samples[-1][0] - samples[0][0]
    for field, modulus, name in [("DR", 1024, "DMA fps"), ("VF", 65536, "scan Hz")]:
        if all(field in v for _, v, _ in samples):
            total = sum((b[1][field] - a[1][field]) % modulus for a, b in pairs)
            print(f"{name}: {total / seconds:.3f} ({total} in {seconds:.3f} s)")
    if all("VF" in v for _, v, _ in samples):
        lost = sum(((b[1]["VF"] >> 16) - (a[1]["VF"] >> 16)) % 65536 for a, b in pairs)
        print(f"incomplete sensor frames: +{lost} (requires VF drop-counter firmware)")
        bad += lost
    return int(bool(bad))


if __name__ == "__main__":
    raise SystemExit(main())
