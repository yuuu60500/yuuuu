// Minimal MT5 terminal emulator: just enough of the MQL5 API to RUN SMC_TickCollector.mq5 on Linux.
// It proves the script's logic (retry, resume, ordering, output bytes). It does NOT prove MetaEditor compiles it.
#pragma once
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <ctime>
#include <filesystem>
#include <fstream>
#include <map>
#include <sstream>
#include <string>
#include <vector>
#include <fcntl.h>
#include <sys/file.h>
#include <unistd.h>
#include <openssl/evp.h>
namespace fs = std::filesystem;
typedef std::string string;
typedef long long mql_long;
typedef unsigned long long mql_ulong;
#define long mql_long
#define ulong mql_ulong
typedef unsigned int uint;
typedef unsigned char uchar;
typedef unsigned short ushort;
typedef mql_long datetime;

template <class T> struct Arr {
  std::vector<T> v;
  T &operator[](mql_long i) { if (i < 0 || i >= (mql_long)v.size()) { fprintf(stderr, "array out of range %lld/%zu\n", i, v.size()); exit(99); } return v[i]; }
  const T &operator[](mql_long i) const { return const_cast<Arr *>(this)->operator[](i); }
};
template <class T> int ArraySize(const Arr<T> &a) { return (int)a.v.size(); }
template <class T> int ArrayResize(Arr<T> &a, int n, int reserve = 0) { if ((size_t)n > a.v.capacity()) a.v.reserve(n + reserve); a.v.resize(n); return n; }
template <class T> void ArrayFree(Arr<T> &a) { a.v.clear(); }
template <class T> int ArrayCopy(Arr<T> &d, const Arr<T> &s, int ds = 0, int ss = 0, int n = -1) {
  if (n < 0) n = (int)s.v.size() - ss;
  if ((int)d.v.size() < ds + n) d.v.resize(ds + n);
  std::copy(s.v.begin() + ss, s.v.begin() + ss + n, d.v.begin() + ds);
  return n;
}

struct MqlTick { datetime time; double bid, ask, last; mql_ulong volume; mql_long time_msc; uint flags; double volume_real; };
struct MqlRates { datetime time; double open, high, low, close; mql_long tick_volume; int spread; mql_long real_volume; };
struct MqlDateTime { int year, mon, day, hour, min, sec, day_of_week, day_of_year; };

enum { COPY_TICKS_ALL = -1, TICK_FLAG_BID = 2 };
enum { FILE_READ = 1, FILE_WRITE = 2, FILE_BIN = 4, FILE_TXT = 16, FILE_ANSI = 32, FILE_REWRITE = 512 };
enum { SYMBOL_DIGITS, SYMBOL_CHART_MODE, SYMBOL_CHART_MODE_BID = 0, SYMBOL_POINT, PERIOD_M5 = 5, SERIES_SYNCHRONIZED, TERMINAL_CONNECTED, TERMINAL_BUILD, TERMINAL_DATA_PATH, ACCOUNT_SERVER, CP_UTF8 = 65001, CRYPT_HASH_SHA256 };
enum { ERR_MARKET_UNKNOWN_SYMBOL = 4301, ERR_HISTORY_NOT_FOUND = 4401, ERR_HISTORY_TIMEOUT = 4403 };
enum { TIME_DATE = 1, TIME_MINUTES = 2, TIME_SECONDS = 4 };
const int INVALID_HANDLE = -1;

inline int g_err = 0;
inline int GetLastError() { return g_err; }
inline void ResetLastError() { g_err = 0; }

// ---- scenario (a text file named by $MT5_SCENARIO) -------------------------------------------------
struct Fault { mql_long from, to, min_span; int times, err; double keep; string kind; };
struct World {
  std::vector<MqlTick> ticks; std::vector<MqlRates> bars; std::vector<Fault> faults;
  string root, server = "Demo-Server", symbol = "EURUSD"; mql_long now = 0; int kill_after = -1, stop_after = -1, offline = 0, m5_lag = 0, digits = 5, calls = 0; mql_long slept = 0;
  World() {
    std::ifstream f(getenv("MT5_SCENARIO")); string k;
    while (f >> k) {
      if (k == "ticks") { string p; f >> p; load_ticks(p); }
      else if (k == "bars") { string p; f >> p; load_bars(p); }
      else if (k == "root") f >> root; else if (k == "server") f >> server; else if (k == "symbol") f >> symbol;
      else if (k == "now") f >> now; else if (k == "kill_after") f >> kill_after; else if (k == "stop_after") f >> stop_after;
      else if (k == "offline") f >> offline; else if (k == "m5_lag") f >> m5_lag; else if (k == "digits") f >> digits;
      else if (k == "fault") { Fault x; f >> x.kind >> x.from >> x.to >> x.min_span >> x.times >> x.err >> x.keep; faults.push_back(x); }
      else { fprintf(stderr, "bad scenario key %s\n", k.c_str()); exit(98); }
    }
  }
  void load_ticks(const string &p) { std::ifstream f(p); MqlTick t; while (f >> t.time_msc >> t.bid >> t.ask >> t.last >> t.volume_real >> t.flags) { t.time = t.time_msc / 1000; t.volume = (mql_ulong)t.volume_real; ticks.push_back(t); } }
  void load_bars(const string &p) { std::ifstream f(p); MqlRates r{}; while (f >> r.time >> r.open >> r.high >> r.low >> r.close >> r.tick_volume) bars.push_back(r); }
};
inline World &W() { static World w; return w; }
inline string g_path(string p) { std::replace(p.begin(), p.end(), '\\', '/'); return W().root + "/" + p; }

// ---- strings, time ---------------------------------------------------------------------------------
inline const char *carg(const string &s) { return s.c_str(); }
template <class T> T carg(T x) { return x; }
template <class... A> string StringFormat(const string &f, const A &...a) { char b[4096]; snprintf(b, sizeof b, f.c_str(), carg(a)...); return b; }
template <class... A> void Print(const A &...a) { std::ostringstream s; (s << ... << a); puts(s.str().c_str()); fflush(stdout); }
template <class... A> void Alert(const A &...a) { Print("ALERT ", a...); }
inline void Comment(const string &) {}
inline mql_long StringToInteger(const string &s) { return atoll(s.c_str()); }
inline string IntegerToString(mql_long n) { return std::to_string(n); }
inline string DoubleToString(double x, int d) { return StringFormat("%.*f", d, x); }
inline int StringLen(const string &s) { return (int)s.size(); }
inline ushort StringGetCharacter(const string &s, int i) { return (uchar)s[i]; }
inline int StringFind(const string &s, const string &a, int from = 0) { size_t p = s.find(a, from); return p == string::npos ? -1 : (int)p; }
inline int StringReplace(string &s, const string &a, const string &b) { int n = 0; for (size_t p = 0; (p = s.find(a, p)) != string::npos; p += b.size(), n++) s.replace(p, a.size(), b); return n; }
inline double MathRound(double x) { return std::round(x); }
template <class T> T MathMax(T a, T b) { return a > b ? a : b; }
template <class T> T MathMin(T a, T b) { return a < b ? a : b; }
inline void TimeToStruct(datetime t, MqlDateTime &m) { time_t x = t; tm g; gmtime_r(&x, &g); m = {g.tm_year + 1900, g.tm_mon + 1, g.tm_mday, g.tm_hour, g.tm_min, g.tm_sec, g.tm_wday, g.tm_yday}; }
inline string TimeToString(datetime t, int mode = TIME_DATE | TIME_MINUTES) {
  MqlDateTime m; TimeToStruct(t, m); string s;
  if (mode & TIME_DATE) s = StringFormat("%04d.%02d.%02d", m.year, m.mon, m.day);
  if (mode & (TIME_MINUTES | TIME_SECONDS)) s += (s.empty() ? "" : " ") + (mode & TIME_SECONDS ? StringFormat("%02d:%02d:%02d", m.hour, m.min, m.sec) : StringFormat("%02d:%02d", m.hour, m.min));
  return s;
}
inline datetime dt(const char *s) { tm g{}; sscanf(s, "%d.%d.%d %d:%d", &g.tm_year, &g.tm_mon, &g.tm_mday, &g.tm_hour, &g.tm_min); g.tm_year -= 1900; g.tm_mon--; return timegm(&g); }
inline string inp(const char *name, const char *v) { const char *e = getenv(name); return e ? e : v; }
template <class T> T inp(const char *name, T v) { const char *e = getenv(name); return !e ? v : strchr(e, '.') ? (T)dt(e) : (T)atoll(e); }

// ---- terminal --------------------------------------------------------------------------------------
inline void Sleep(int ms) { W().slept += ms; if (W().offline > 0) W().offline--; }
inline bool IsStopped() { return W().stop_after >= 0 && W().calls >= W().stop_after; }
inline mql_long TerminalInfoInteger(int k) { return k == TERMINAL_BUILD ? 5000 : W().offline == 0; }
inline string TerminalInfoString(int) { return "DATA"; }
inline string AccountInfoString(int) { return W().server; }
inline datetime TimeTradeServer() { return W().now; }
inline bool SymbolSelect(const string &s, bool) { if (s == W().symbol) return true; g_err = ERR_MARKET_UNKNOWN_SYMBOL; return false; }
inline mql_long SymbolInfoInteger(const string &, int k) { return k == SYMBOL_DIGITS ? W().digits : SYMBOL_CHART_MODE_BID; }
inline double SymbolInfoDouble(const string &, int) { return std::pow(10, -W().digits); }
inline mql_long SeriesInfoInteger(const string &, int, int) { return W().m5_lag <= 0; }
inline int CopyRates(const string &, int, datetime a, datetime b, Arr<MqlRates> &out) {
  out.v.clear();
  for (auto &r : W().bars) if (r.time >= a && r.time <= b) out.v.push_back(r);
  if (W().m5_lag > 0) { W().m5_lag--; out.v.resize(out.v.size() / 2); }                    // history still loading
  if (out.v.empty()) { g_err = ERR_HISTORY_NOT_FOUND; return -1; }
  return (int)out.v.size();
}
inline int CopyTicksRange(const string &, Arr<MqlTick> &out, int flags, mql_ulong a, mql_ulong b) {
  World &w = W();
  if (flags != COPY_TICKS_ALL) exit(97);
  if (w.kill_after >= 0 && w.calls >= w.kill_after) { fprintf(stderr, "KILLED\n"); _exit(9); }  // power cut
  w.calls++;
  printf("CALL %llu %llu\n", a, b);
  out.v.clear();
  for (auto &t : w.ticks) if ((mql_ulong)t.time_msc >= a && (mql_ulong)t.time_msc <= b) out.v.push_back(t);
  for (auto &f : w.faults) {
    if (f.times == 0 || (mql_long)a > f.to || (mql_long)b < f.from || (mql_long)(b - a + 1) < f.min_span) continue;
    if (f.kind == "empty" && !out.v.empty()) continue;                                          // error only when the range holds no quote at all
    if (f.times > 0) f.times--;
    size_t n = out.v.size();
    if (f.kind == "tail") out.v.resize((size_t)(n * f.keep));                                  // truncated at the end
    if (f.kind == "head") out.v.erase(out.v.begin(), out.v.begin() + (size_t)(n * (1 - f.keep)));   // truncated at the start
    if (f.kind == "middle" && n > 4) out.v.erase(out.v.begin() + n / 2);                        // one quote lost inside a bar
    if (f.kind == "swap" && n > 9) std::swap(out.v[1], out.v[n - 2]);                           // time goes backwards
    g_err = f.err;
    if (f.err && out.v.empty()) return -1;
  }
  return (int)out.v.size();
}

// ---- files -----------------------------------------------------------------------------------------
struct Handle { FILE *f; };
inline std::map<int, Handle> g_files; inline int g_next = 1;
inline int FileOpen(const string &p, int flags, short = '\t', uint = 0) {
  string q = g_path(p);
  if (flags & FILE_WRITE) fs::create_directories(fs::path(q).parent_path());
  FILE *f = fopen(q.c_str(), flags & FILE_WRITE ? (flags & FILE_READ ? "r+b" : "wb") : "rb");
  if (f && flock(fileno(f), LOCK_EX | LOCK_NB)) { fclose(f); f = nullptr; }                    // no FILE_SHARE_* = exclusive
  if (!f) { g_err = 5004; return INVALID_HANDLE; }
  g_files[g_next] = {f}; return g_next++;
}
inline void FileClose(int h) { fclose(g_files.at(h).f); g_files.erase(h); }
inline mql_ulong FileSize(int h) { FILE *f = g_files.at(h).f; mql_long p = ftell(f); fseek(f, 0, SEEK_END); mql_long n = ftell(f); fseek(f, p, SEEK_SET); return n; }
template <class T> uint FileWriteArray(int h, const Arr<T> &a, int s = 0, int n = -1) { if (n < 0) n = (int)a.v.size() - s; return (uint)fwrite(a.v.data() + s, sizeof(T), n, g_files.at(h).f); }
template <class T> uint FileReadArray(int h, Arr<T> &a, int s = 0, int n = -1) { if (n < 0) n = (int)((FileSize(h) - ftell(g_files.at(h).f)) / sizeof(T)); if ((int)a.v.size() < s + n) a.v.resize(s + n); return (uint)fread(a.v.data() + s, sizeof(T), n, g_files.at(h).f); }
inline uint FileWriteString(int h, const string &s) { return (uint)fwrite(s.data(), 1, s.size(), g_files.at(h).f); }
inline string FileReadString(int h) { string s; int c; FILE *f = g_files.at(h).f; while ((c = fgetc(f)) != EOF && c != '\n') if (c != '\r') s += (char)c; return s; }
inline bool FileIsExist(const string &p) { return fs::is_regular_file(g_path(p)); }
inline bool FileDelete(const string &p) { std::error_code e; bool ok = fs::remove(g_path(p), e); if (!ok) g_err = 5019; return ok; }
inline bool FileMove(const string &a, int, const string &b, int mode) { if (FileIsExist(b) && !(mode & FILE_REWRITE)) { g_err = 5019; return false; } std::error_code e; fs::rename(g_path(a), g_path(b), e); return !e; }
inline int CryptEncode(int, const Arr<uchar> &d, const Arr<uchar> &, Arr<uchar> &out) {
  uint n = 0; out.v.resize(32); EVP_Digest(d.v.data(), d.v.size(), out.v.data(), &n, EVP_sha256(), nullptr); return (int)n;
}
