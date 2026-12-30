"""v1.01 定向修复的测试（FIX-01 / 02 / 03）。运行环境与 test_tick_collector.py 相同，原 27 项不改动。"""
import glob, os, pathlib, re, sys, tempfile, unittest
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import test_tick_collector as T
from test_tick_collector import BARS, TICKS, bt, ms

SLOT = bt.M5
_tmp = T.TMP


def setUpModule():
    T.TMP = tempfile.TemporaryDirectory()
    T.setUpModule()


def tearDownModule():
    T.TMP.cleanup()
    T.TMP = _tmp


def in_day(t, d):
    return ms(d) <= t < ms(d) + bt.DAY


class Case(T.Case):
    def drop(self, ticks=lambda t: False, bars=lambda t: False):
        self.ticks = [x for x in self.ticks if not ticks(x[0])]
        self.bars = {t: v for t, v in self.bars.items() if not bars(t)}

    def refused(self, word, day, **k):
        """未通过: RESULT: FAILED，没有 CSV，该日有明确记录。"""
        self.run_(ok=False, **k)
        self.assertEqual(self.csvs(), [])
        line = self.day_line(day)
        self.assertIn(word, line)
        return line

    def day_line(self, day):
        return next(x for x in self.out.splitlines() if x.startswith(day) and " 次未通过" not in x)

    def fault(self, a, b, times=-1, err=4403, kind="tail", keep=.5):
        return f"{kind} {ms(a)} {ms(b) - 1} 0 {times} {err} {keep}"


class Fix01_FailureIsNotAHoliday(Case):
    SAT = dict(to="2025.12.07")
    XMAS = dict(frm="2025.12.24", to="2025.12.26")

    def test_weekend_is_closed_when_requests_succeed(self):
        self.run_(**self.SAT)
        for d in ("2025-12-06", "2025-12-07"):
            self.assertIn("休市", self.day_line(d)); self.assertIn("周末", self.day_line(d))

    def test_weekend_timeout_is_a_failure(self):
        self.assertIn("4403", self.refused("失败", "2025-12-06", faults=[self.fault("2025-12-06", "2025-12-07")], **self.SAT))

    def test_weekend_timeout_that_recovers_is_closed(self):
        self.run_(faults=[self.fault("2025-12-06", "2025-12-07", times=2)], **self.SAT)
        self.assertIn("休市", self.day_line("2025-12-06"))

    def test_error_on_every_empty_range_is_resolved_by_a_request_spanning_both_sides(self):
        self.run_(faults=[self.fault("2025-12-06", "2025-12-08", kind="empty", err=4401)], **self.SAT)
        self.assertIn("休市", self.day_line("2025-12-06"))
        a, b = self.calls[-1]
        self.assertTrue(a < ms("2025-12-06") and b >= ms("2025-12-08"))                       # 前后两侧都有报价，中间确实没有

    def test_spanning_request_that_also_errors_proves_nothing(self):
        self.refused("失败", "2025-12-06", faults=[self.fault("2025-12-06", "2025-12-07", keep=1)], **self.SAT)

    def test_spanning_request_truncated_without_an_error_proves_nothing(self):
        wide = f"tail {ms('2025-12-06')} {ms('2025-12-08') - 1} {25 * 3_600_000} -1 0 .5"
        self.refused("失败", "2025-12-06", faults=[self.fault("2025-12-06", "2025-12-08", kind="empty", err=4401), wide], **self.SAT)

    def test_weekday_is_never_closed_as_a_weekend(self):
        self.drop(*[lambda t: bt.weekday(t) == 2] * 2)                                         # 所有周三都没有行情
        self.refused("待核验", "2025-12-03")

    def test_christmas_is_closed_by_the_confirmed_record(self):
        self.run_(**self.XMAS)
        self.assertIn("休市", self.day_line("2025-12-25")); self.assertIn("已确认", self.day_line("2025-12-25"))

    def test_christmas_timeout_is_a_failure(self):
        self.assertIn("4403", self.refused("失败", "2025-12-25", faults=[self.fault("2025-12-25", "2025-12-26")], **self.XMAS))

    def test_unconfirmed_weekday_without_m5_and_ticks_needs_review(self):
        self.drop(*[lambda t: in_day(t, "2025-12-03")] * 2)
        self.assertNotIn("休市（", self.refused("待核验", "2025-12-03"))
        self.run_(env={"InpHolidays": "2025.12.25, 2025.12.03"})                               # 核实后写入休市记录
        self.assertIn("休市", self.day_line("2025-12-03"))

    def test_christmas_without_a_record_needs_review(self):
        self.refused("待核验", "2025-12-25", env={"InpHolidays": ""}, **self.XMAS)

    def test_empty_saturday_needs_review_if_the_symbol_trades_on_saturdays(self):
        for d in ("2025-11-22", "2025-11-29", "2025-12-13", "2025-12-20"):
            self.bars = {**self.bars, ms(d): (116000, 116000, 116000, 116000)}
            self.ticks = sorted(self.ticks + [(ms(d) + 5, 116000, 116002, 6)])
        self.refused("待核验", "2025-12-06", **self.SAT)

    def test_history_gap_m5_without_ticks_is_a_failure(self):
        self.drop(ticks=lambda t: in_day(t, "2025-12-03"))
        self.assertNotIn("休市", self.refused("失败", "2025-12-03"))


class Fix02_TwoWayCheck(Case):
    def hole(self, start, n):
        return lambda t: ms(start) <= t < ms(start) + n * SLOT

    def test_ticks_without_any_m5_that_day_need_review(self):
        self.drop(bars=lambda t: in_day(t, "2025-12-03"))
        self.refused("待核验", "2025-12-03")

    def test_weekend_ticks_without_m5_need_review(self):
        self.ticks = sorted(self.ticks + [(ms("2025-12-06 10:00") + i, 116000, 116002, 6) for i in range(20)])
        self.refused("待核验", "2025-12-06", to="2025.12.07")

    def test_ticks_on_a_confirmed_holiday_contradict_the_record(self):
        self.ticks = sorted(self.ticks + [(ms("2025-12-25 10:00") + i, 116000, 116002, 6) for i in range(20)])
        self.refused("待核验", "2025-12-25", frm="2025.12.24", to="2025.12.26")

    def test_one_slot_with_ticks_but_no_m5_needs_review_and_is_named(self):
        self.drop(bars=self.hole("2025-12-03 14:35", 1))
        self.assertIn("2025.12.03 14:35", self.refused("待核验", "2025-12-03"))

    def test_slot_with_only_abnormal_quotes_is_recorded_not_blocked(self):
        h = self.hole("2025-12-03 14:35", 1)
        self.drop(ticks=h, bars=h)
        self.ticks = sorted(self.ticks + [(ms("2025-12-03 14:36"), 116100, 116000, 6), (ms("2025-12-03 14:37"), 0, 116000, 6)])
        self.run_()
        self.assertIn("仅异常报价 1 段", self.day_line("2025-12-03"))
        self.assertIn(b"14:36:00.000\t1.16100\t1.16000", self.read(T.WEEK))                    # 原始报价仍然保留

    def test_slot_where_only_ask_moved_is_recorded_not_blocked(self):
        h = self.hole("2025-12-03 14:35", 1)
        self.drop(ticks=h, bars=h)
        bid = [x for x in self.ticks if x[0] < ms("2025-12-03 14:35")][-1][1]
        self.ticks = sorted(self.ticks + [(ms("2025-12-03 14:36") + i, bid, bid + 5 + i, 4) for i in range(3)])
        self.run_()
        self.assertIn("仅 Ask 变动 1 段", self.day_line("2025-12-03"))

    def test_short_quiet_period_missing_on_both_sides_is_recorded(self):                       # 年度 M5 中交易日最多缺 3 根
        h = self.hole("2025-12-03 23:45", 3)
        self.drop(h, h)
        self.run_()
        self.assertIn("两边都没有 3 段", self.day_line("2025-12-03")); self.assertIn("2025.12.03 23:45", self.day_line("2025-12-03"))

    def test_longer_gap_missing_on_both_sides_needs_review(self):
        h = self.hole("2025-12-03 14:00", 4)
        self.drop(h, h)
        self.assertIn("2025.12.03 14:00", self.refused("待核验", "2025-12-03"))

    def test_regular_daily_break_is_not_a_gap(self):
        h = lambda t: t % bt.DAY >= 23 * 3_600_000
        self.drop(h, h)
        self.run_()
        self.assertIn("两边都没有 0 段", self.day_line("2025-12-03"))


class Fix03_CacheFollowsM5(Case):
    K = ms("2025-12-03 14:35")

    def change(self, f):
        self.bars = {**BARS, self.K: f(*BARS[self.K])}

    def test_changed_m5_that_no_longer_matches_fails_and_retires_the_old_csv(self):
        self.run_()
        old = self.read(T.WEEK)
        self.change(lambda o, h, l, c: (o, h + 20, l, c))
        self.refused("失败", "2025-12-03")
        self.assertEqual(self.days_requested(), ["2025-12-03"])
        self.assertEqual(self.read(T.WEEK[:-4] + ".old"), old)                                 # 改名保留，不会再被 Python 读取

    def test_changed_m5_that_still_matches_is_checked_again_and_passes(self):
        self.run_()
        self.change(lambda o, h, l, c: (h if o != h else l, h, l, c))                          # 只有开盘价变化
        self.run_()
        self.assertEqual(self.days_requested(), ["2025-12-03"])
        self.assertEqual(self.read(T.WEEK), self.expected("2025-12-01", "2025-12-06"))
        self.run_()
        self.assertEqual(self.calls, [])                                                       # 新指纹已保存

    def test_m5_that_disappeared_needs_review(self):
        self.run_()
        self.drop(bars=lambda t: in_day(t, "2025-12-03"))
        self.refused("待核验", "2025-12-03")

    def test_saved_day_survives_a_temporary_m5_change(self):
        self.run_()
        self.change(lambda o, h, l, c: (o, h + 20, l, c))
        self.run_(ok=False)
        self.bars = BARS
        self.run_()
        self.assertEqual((self.calls, self.read(T.WEEK)), ([], self.expected("2025-12-01", "2025-12-06")))

    def test_v100_cache_is_not_trusted(self):
        self.run_()
        for p in glob.glob(self.root + "/**/*.ok", recursive=True):
            s = pathlib.Path(p).read_text("utf-8").split("\n")
            s[0] = "1|Demo-Server|EURUSD|5\r"
            pathlib.Path(p).write_text("\n".join(s), "utf-8", newline="")
        self.run_()
        self.assertEqual(len(self.days_requested()), 5)


if __name__ == "__main__":
    unittest.main()
