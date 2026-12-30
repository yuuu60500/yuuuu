"""SMC_TickCollector.mq5 的行为测试。

脚本在模拟终端里真实运行，输出交给 SMC Quant Research 的原版 Python 程序读取和核验。
用法: SMC_QUANT_DIR=<SMC_Quant_Research 文件夹> python3 -B -m unittest test_tick_collector -v
"""
import fcntl, glob, hashlib, os, pathlib, random, re, subprocess, sys, tempfile, unittest
from datetime import date, datetime, timedelta

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
sys.path.insert(0, os.environ["SMC_QUANT_DIR"])
import backtest as bt, check_market as cm
import build as builder

MIN = 60_000
HOLIDAYS = ("2025-12-25", "2026-01-01")
ms = lambda s: bt.to_ms(*(s if " " in s else s + " 00:00").split(" "))
TMP = tempfile.TemporaryDirectory()
EXE = None


def setUpModule():
    global EXE
    EXE = builder.build(TMP.name)


def tearDownModule():
    TMP.cleanup()


def market(first="2025-11-20", last="2026-01-10", per_bar=6):
    """每根 M5 约 per_bar 笔的合成行情。含同毫秒多笔报价、单边变动、重复报价、非常规 Flags。返回 (ticks, bars)，价格为整数 point。"""
    rnd, ticks, bars, bid, ask = random.Random(7), [], {}, 116000, 116002
    d, end = date.fromisoformat(first), date.fromisoformat(last)
    while d <= end:
        if d.weekday() < 5 and d.isoformat() not in HOLIDAYS:
            for k in range(288):
                t0, group = ms(d.isoformat()) + k * bt.M5, []
                times = sorted(rnd.randrange(bt.M5) for _ in range(per_bar))
                times[2] = times[1]                                     # 同一毫秒多笔
                if k == 0:
                    times[0] = 0                                        # 恰好 00:00:00.000
                if k == 287:
                    times[-1] = bt.M5 - 1                               # 恰好 23:59:59.999
                for t in times:
                    f = rnd.choice((2, 4, 6, 6, 134))
                    if f & 2: bid += rnd.choice((-3, -2, -1, 1, 2, 3))
                    if f & 4 or ask < bid: ask, f = bid + rnd.randrange(0, 6), f | 4
                    ticks.append((t0 + t, bid, ask, f)); group.append(bid)
                bars[t0] = (group[0], max(group), min(group), group[-1])
        d += timedelta(days=1)
    return ticks, bars


TICKS, BARS = market()


class Case(unittest.TestCase):
    def setUp(self):
        t = tempfile.TemporaryDirectory()
        self.addCleanup(t.cleanup)
        self.dir = t.name
        self.root = os.path.join(t.name, "Files")
        self.ticks, self.bars = TICKS, BARS

    def run_(self, frm="2025.12.01", to="2025.12.05", now="2026-01-09", ok=True, env=None, **scenario):
        P = lambda n: os.path.join(self.dir, n)
        with open(P("ticks"), "w") as f:
            f.writelines(f"{t} {b / 1e5} {a / 1e5} 0 0 {g}\n" for t, b, a, g in self.ticks)
        with open(P("bars"), "w") as f:
            f.writelines(f"{t // 1000} {o / 1e5} {h / 1e5} {l / 1e5} {c / 1e5} 6\n" for t, (o, h, l, c) in sorted(self.bars.items()))
        lines = [f"ticks {P('ticks')}", f"bars {P('bars')}", f"root {self.root}", f"now {ms(now) // 1000}"]
        lines += [f"fault {x}" for x in scenario.pop("faults", ())] + [f"{k} {v}" for k, v in scenario.items()]
        pathlib.Path(P("scenario")).write_text("\n".join(lines))
        r = subprocess.run([EXE], env={**os.environ, "MT5_SCENARIO": P("scenario"), "InpDateFrom": frm, "InpDateTo": to, **(env or {})}, capture_output=True, text=True, timeout=300)
        self.out = r.stdout
        self.calls = [tuple(map(int, x)) for x in re.findall(r"^CALL (\d+) (\d+)$", r.stdout, re.M)]
        if ok is not None:
            self.assertIn("RESULT: OK" if ok else "RESULT: FAILED", r.stdout, r.stdout[-3000:] + r.stderr)
            self.assertNotIn("RESULT: FAILED" if ok else "RESULT: OK", r.stdout)
            self.assertEqual(r.returncode, 0, r.stderr)
        return r

    def csvs(self):
        return sorted(os.path.relpath(p, self.root) for p in glob.glob(self.root + "/**/*.csv", recursive=True))

    def expected(self, a, b):
        """[a, b) 内应写出的完整文件内容。"""
        rows = "".join(f"{bt.show(t)[:10].replace('-', '.')}\t{bt.show(t)[11:]}\t{x / 1e5:.5f}\t{y / 1e5:.5f}\t\t\t{g}\r\n" for t, x, y, g in TICKS if ms(a) <= t < ms(b))
        return ("<DATE>\t<TIME>\t<BID>\t<ASK>\t<LAST>\t<VOLUME>\t<FLAGS>\r\n" + rows).encode()

    def read(self, rel):
        return pathlib.Path(self.root, rel).read_bytes()

    def days_requested(self):
        return sorted({bt.show(a)[:10] for a, b in self.calls})


DEC = "SMC_Ticks/EURUSD/2025-12/EURUSD_ticks_20251201_20251231.csv"
WEEK = "SMC_Ticks/EURUSD/2025-12/EURUSD_ticks_20251201_20251205.csv"


class Output(Case):
    def test_whole_month_is_byte_exact_and_passes_the_python_check(self):
        self.run_(to="2025.12.31")
        self.assertEqual(self.csvs(), [DEC])
        self.assertEqual(self.read(DEC), self.expected("2025-12-01", "2026-01-01"))
        bars = {t: (h, l, c) for t, (o, h, l, c) in BARS.items()}
        rng = ("2025-12-01", "2026-01-01")
        r = cm.check_ticks([os.path.join(self.root, os.path.dirname(DEC))], bars, rng)
        self.assertEqual(cm.tick_problems(r, bars, rng), [])
        want = [(t, x, y) for t, x, y, g in TICKS if ms(rng[0]) <= t < ms(rng[1])]
        self.assertEqual((r["ticks"], r["one_sided"], r["ask_below_bid"], r["outside"], r["closed_days"]), (len(want), 0, 0, 0, ["2025-12-25"]))
        self.assertGreater(r["same_ms"], 0)
        self.assertEqual(list(bt.merged([os.path.join(self.root, DEC)])), want)       # 顺序、毫秒、价格全部不变

    def test_each_calendar_month_gets_its_own_file(self):
        self.run_("2025.12.29", "2026.01.02")
        self.assertEqual(self.csvs(), ["SMC_Ticks/EURUSD/2025-12/EURUSD_ticks_20251229_20251231.csv", "SMC_Ticks/EURUSD/2026-01/EURUSD_ticks_20260101_20260102.csv"])
        self.assertEqual(self.read(self.csvs()[1]), self.expected("2026-01-01", "2026-01-03"))

    def test_report_has_hash_and_counts(self):
        self.run_(to="2025.12.31")
        text = pathlib.Path(self.root, "SMC_Ticks/EURUSD/report_20251201_20251231.txt").read_text("utf-8")
        body = b"".join(self.read(DEC).split(b"\r\n", 1)[1:])
        day = b"".join(x + b"\r\n" for x in body.split(b"\r\n") if x.startswith(b"2025.12.09"))
        self.assertIn(hashlib.sha256(day).hexdigest(), text.lower())
        self.assertIn(f"{body.count(b'\n')} 笔", text)
        self.assertIn("RESULT: OK", text)
        self.assertIn("2025-12-25 周四 休市", text)

    def test_other_symbol_and_digits(self):
        self.run_(to="2025.12.01", symbol="USDJPY.r", digits=3, env={"InpSymbol": "USDJPY.r"})
        self.assertEqual(self.csvs(), ["SMC_Ticks/USDJPY.r/2025-12/USDJPY.r_ticks_20251201_20251201.csv"])
        self.assertRegex(self.read(self.csvs()[0]).split(b"\r\n")[1], rb"^2025\.12\.01\t00:00:00\.000\t\d\.\d{3}\t\d\.\d{3}\t\t\t\d+$")

    def test_zero_price_and_crossed_quotes_are_kept_raw(self):
        t0 = next(i for i, x in enumerate(TICKS) if x[0] >= ms("2025-12-01 10:00"))
        self.ticks = TICKS[:t0 + 1] + [(TICKS[t0][0], TICKS[t0][1] + 900, TICKS[t0][1], 2), (TICKS[t0][0], 0, TICKS[t0][2], 4)] + TICKS[t0 + 1:]
        self.run_(to="2025.12.01")
        n = len([1 for x in self.ticks if ms("2025-12-01") <= x[0] < ms("2025-12-02")])
        self.assertEqual(self.read(self.csvs()[0]).count(b"\n") - 1, n)


class Retry(Case):
    def fault(self, kind, a, b, min_span_h=0, times=1, err=0, keep=.5):
        return f"{kind} {ms(a)} {ms(b) - 1} {min_span_h * 3_600_000} {times} {err} {keep}"

    def good(self, **k):
        self.run_(**k)
        self.assertEqual(self.read(WEEK), self.expected("2025-12-01", "2025-12-06"))

    def test_timeout_with_partial_data_is_not_accepted(self):
        self.good(faults=[self.fault("tail", "2025-12-02", "2025-12-03", times=3, err=4403)])

    def test_silent_truncation_is_caught_by_m5(self):
        self.good(faults=[self.fault("head", "2025-12-02", "2025-12-03", times=2), self.fault("tail", "2025-12-04", "2025-12-05", times=2)])

    def test_single_lost_quote_is_caught_by_the_second_request(self):
        self.good(faults=[self.fault("middle", "2025-12-02", "2025-12-03", times=1)])

    def test_long_requests_always_truncated_falls_back_to_short_ones(self):
        self.good(faults=[self.fault("head", "2025-12-01", "2025-12-06", min_span_h=6, times=-1, keep=.3)])

    def test_backwards_time_is_retried_never_sorted(self):
        self.good(faults=[self.fault("swap", "2025-12-02", "2025-12-03", times=1)])

    def test_persistent_backwards_time_fails(self):
        self.run_(ok=False, faults=[self.fault("swap", "2025-12-02", "2025-12-03", times=-1)])
        self.assertIn("倒序", self.out); self.assertEqual(self.csvs(), [])

    def test_persistent_error_fails_even_if_the_ticks_look_complete(self):
        self.run_(ok=False, faults=[self.fault("tail", "2025-12-02", "2025-12-03", times=-1, err=4403, keep=1)])
        self.assertIn("4403", self.out); self.assertEqual(self.csvs(), [])

    def test_waits_for_connection_and_m5_history(self):
        self.good(offline=5, m5_lag=3)

    def test_permanent_gap_fails_without_a_csv_and_only_that_day_is_retried(self):
        gap = self.fault("tail", "2025-12-03", "2025-12-04", times=-1)
        self.run_(ok=False, faults=[gap])
        self.assertEqual(self.csvs(), [])
        self.assertIn("2025-12-03", self.out.split("RESULT")[0])
        self.good()
        self.assertEqual(self.days_requested(), ["2025-12-03"])

    def test_m5_high_low_mismatch_fails_and_names_the_bar(self):
        k = ms("2025-12-03 14:35")
        o, h, l, c = BARS[k]
        self.bars = {**BARS, k: (o, h + 20, l, c)}
        self.run_(ok=False)
        self.assertEqual(self.csvs(), [])
        self.assertIn("2025.12.03 14:35", self.out)

    def test_retry_count_is_bounded(self):
        self.run_(ok=False, faults=[self.fault("tail", "2025-12-03", "2025-12-04", times=-1, err=4403)], env={"InpRetries": "4"})
        self.assertLessEqual(len([1 for a, b in self.calls if bt.show(a)[:10] == "2025-12-03"]), 4)   # 每次在第一段就失败


class Resume(Case):
    def test_power_cut_then_continue(self):
        r = self.run_(ok=None, kill_after=13)
        self.assertEqual(r.returncode, 9)
        self.assertEqual(self.csvs(), [])
        self.run_()
        self.assertNotIn("2025-12-01", self.days_requested())
        self.assertEqual(self.read(WEEK), self.expected("2025-12-01", "2025-12-06"))

    def test_user_stop_then_continue(self):
        self.run_(ok=False, stop_after=7)
        self.assertEqual(self.csvs(), [])
        self.run_()
        self.assertEqual(self.read(WEEK), self.expected("2025-12-01", "2025-12-06"))

    def test_finished_run_requests_nothing_again(self):
        self.run_(); first = self.read(WEEK)
        self.run_()
        self.assertEqual((self.calls, self.read(WEEK)), ([], first))

    def test_damaged_day_is_downloaded_again(self):
        self.run_()
        p = [x for x in glob.glob(self.root + "/**/*", recursive=True) if "20251203" in os.path.basename(x) and os.path.getsize(x) > 10_000]
        self.assertEqual(len(p), 1)
        b = bytearray(pathlib.Path(p[0]).read_bytes()); b[5000] ^= 1; pathlib.Path(p[0]).write_bytes(b)
        self.run_()
        self.assertEqual(self.days_requested(), ["2025-12-03"])
        self.assertEqual(self.read(WEEK), self.expected("2025-12-01", "2025-12-06"))

    def test_other_server_never_mixes_with_saved_days(self):
        self.run_(to="2025.12.03")
        self.run_(server="Other-Server")
        self.assertIn("2025-12-01", self.days_requested())


class Guards(Case):
    def test_today_and_future_are_refused(self):
        for now in ("2025-12-05 23:59", "2025-12-03"):
            self.run_(ok=False, now=now)
            self.assertEqual(self.calls, [])

    def test_reversed_range_and_unknown_symbol_are_refused(self):
        self.run_("2025.12.05", "2025.12.01", ok=False)
        self.run_(ok=False, env={"InpSymbol": "NOPE"})
        self.assertEqual(self.calls, [])

    def test_second_copy_running_at_the_same_time_is_refused(self):
        p = pathlib.Path(self.root, "SMC_Ticks/EURUSD/work/lock"); p.parent.mkdir(parents=True)
        with open(p, "wb") as f:
            fcntl.flock(f, fcntl.LOCK_EX)
            self.run_(ok=False)
        self.assertEqual(self.calls, [])

    def test_missing_m5_is_not_a_holiday(self):
        self.bars = {t: v for t, v in BARS.items() if t < ms("2025-12-04")}
        self.ticks = [x for x in TICKS if x[0] < ms("2025-12-04")]
        self.run_(ok=False)
        self.assertEqual(self.csvs(), [])

    def test_no_trading_calls_in_source(self):
        src = pathlib.Path(builder.SCRIPT).read_text("utf-8-sig")
        self.assertIsNone(re.search(r"\b(OrderSend\w*|OrderCheck|OrderCalc\w*|CTrade|MqlTradeRequest|PositionSelect\w*|PositionClose\w*|WebRequest|#import|#include)\b", src))
        self.assertTrue(pathlib.Path(builder.SCRIPT).read_bytes().startswith(b"\xef\xbb\xbf"))      # 中文需要 BOM，MetaEditor 才不会乱码


class ManualExport(Case):
    """MT5 手动导出: 未变动的一侧留空。与脚本输出放在同一文件夹时，原版合并规则必须给出同样的序列。"""
    def test_merges_with_manual_exports(self):
        self.run_()
        H = "<DATE>\t<TIME>\t<BID>\t<ASK>\t<LAST>\t<VOLUME>\t<FLAGS>\n"
        def manual(a, b):
            rows = [x for x in TICKS if ms(a) <= x[0] < ms(b)]
            return H + "".join(f"{bt.show(t)[:10].replace('-', '.')}\t{bt.show(t)[11:]}\t{f'{x / 1e5:.5f}' if g & 2 or not i else ''}\t{f'{y / 1e5:.5f}' if g & 4 or not i else ''}\t\t\t{g}\n" for i, (t, x, y, g) in enumerate(rows))
        want = [(t, x, y) for t, x, y, g in TICKS if ms("2025-12-01") <= t < ms("2025-12-06")]
        for a, b in (("2025-12-01", "2025-12-06"), ("2025-12-02", "2025-12-04"), ("2025-12-02 07:13", "2025-12-03 11:02")):
            p = os.path.join(self.dir, "manual.csv")
            pathlib.Path(p).write_text(manual(a, b))
            info = {}
            self.assertEqual(list(bt.merged([p, os.path.join(self.root, WEEK)], info)), want)
            self.assertGreater(info["overlap"], 0)


if __name__ == "__main__":
    unittest.main()
