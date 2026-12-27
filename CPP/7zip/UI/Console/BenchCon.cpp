// BenchCon.cpp

#include "StdAfx.h"

#include "../Common/Bench.h"

#include "BenchCon.h"
#include "ConsoleClose.h"

#ifdef __APPLE__
#include <initializer_list>
#include "../../../Common/StringToInt.h"
#include "../../../Windows/SystemInfo.h"

namespace {

// The macOS GUI is a separate process. Use the same entry point, properties,
// and callbacks as CThreadBenchmark::Process in GUI/BenchmarkDialog.cpp.
// The ordinary "7zz b" path below keeps its standard console sweep.
struct CGuiBench Z7_final: public IBenchCallback, public IBenchFreqCallback
{
  FILE *Out;
  UInt64 Dictionary;
  UInt64 LastTime;
  UInt32 Pass;

  explicit CGuiBench(FILE *out): Out(out), Dictionary(0), LastTime(0), Pass(0) {}

  HRESULT Emit(const char *tag, std::initializer_list<UInt64> values)
  {
    if (NConsoleClose::TestBreakSignal())
      return E_ABORT;
    AString line("GUI ");
    line += tag;
    for (const UInt64 v: values)
    {
      line.Add_Space();
      line.Add_UInt64(v);
    }
    line.Add_LF();
    return fputs(line, Out) < 0 || fflush(Out) ? E_FAIL : S_OK;
  }

  HRESULT AddCpuFreq(unsigned threads, UInt64 freq, UInt64 usage) Z7_override
  {
    return Emit("FREQ", {threads, freq, Benchmark_GetUsage_Percents(usage)});
  }

  HRESULT FreqsFinished(unsigned threads) Z7_override
  {
    return Emit("FREQEND", {threads});
  }

  HRESULT Result(const CBenchInfo &info, bool encode, bool final)
  {
    // Bench sends intermediate progress only from the first worker, then
    // issues the final measurement after all workers have joined.
    if (NConsoleClose::TestBreakSignal())
      return E_ABORT;
    if (!final && LastTime && info.GlobalTime < LastTime + info.GlobalFreq / 10)
      return S_OK;
    LastTime = final ? 0 : info.GlobalTime;
    const UInt64 d = !final && Dictionary > info.UnpackSize ? info.UnpackSize : Dictionary;
    CTotalBenchRes res;
    res.Init();
    res.Rating = encode ? info.GetRating_LzmaEnc(d) : info.GetRating_LzmaDec();
    res.Generate_From_BenchInfo(info);
    return Emit(encode ? "ENC" : "DEC", {Pass, final ? 1u : 0u,
        info.Get_UnpackSize_Full(), res.Speed, res.Usage, res.RPU, res.Rating});
  }

  HRESULT SetEncodeResult(const CBenchInfo &info, bool final) Z7_override
  {
    return Result(info, true, final);
  }

  HRESULT SetDecodeResult(const CBenchInfo &info, bool final) Z7_override
  {
    return Result(info, false, final);
  }
};

static HRESULT RunGuiBench(DECL_EXTERNAL_CODECS_LOC_VARS
    const CObjectVector<CProperty> &props, UInt32 passes, FILE *out)
{
  const UInt32 cpus = NWindows::NSystem::GetNumberOfProcessors();
  const UInt32 defaultThreads = cpus > 1 ? cpus & ~1u : 1;
  UInt32 threads = defaultThreads;
  UInt32 kib = 0;
  unsigned mode = 0;
  FOR_VECTOR(i, props)
  {
    const CProperty &p = props[i];
    UString name(p.Name);
    name.MakeLower_Ascii();
    if (name.IsEqualTo("gui"))
    {
      if (mode)
        return E_INVALIDARG;
      if (p.Value.IsEqualTo("1")) mode = 1;      // first batch
      else if (p.Value.IsEqualTo("2")) mode = 2; // metadata only
      else if (p.Value.IsEqualTo("3")) mode = 3; // continuation
      else return E_INVALIDARG;
      continue;
    }
    if (!p.Value.IsEmpty())
      return E_INVALIDARG;
    const wchar_t *end;
    if (name.IsPrefixedBy("mt"))
    {
      threads = ConvertStringToUInt32(name.Ptr(2), &end);
      if (*end || !threads || threads > 4096 || threads > cpus * 2 ||
          (threads > 1 && (threads & 1)))
        return E_INVALIDARG;
    }
    else if (name.IsPrefixedBy("d"))
    {
      kib = ConvertStringToUInt32(name.Ptr(1), &end);
      if (*end != L'k' || end[1] || kib < 256 || kib > (1u << 22))
        return E_INVALIDARG;
    }
    else return E_INVALIDARG;
  }

  if (!passes || passes > 10000000)
    return E_INVALIDARG;
  size_t ram = 0;
  if (!NWindows::NSystem::GetRamSize(ram) || !ram)
    return E_FAIL;
  const UInt64 limit = ram / 16 * 15;
  UInt64 defaultDict = 1u << 25;
  while (defaultDict > (1u << kBenchMinDicLogSize) &&
      GetBenchMemoryUsage(defaultThreads, 5, defaultDict, false) + (1u << 20) > limit)
    defaultDict >>= 1;

  CGuiBench gui(out);
  gui.Dictionary = kib ? (UInt64)kib << 10 : defaultDict;
  const UInt64 required = GetBenchMemoryUsage(threads, 5, gui.Dictionary, false);
  AString cpu, registers, features;
  GetCpuName_MultiLine(cpu, registers);
  cpu.Replace('\n', ' ');
  GetOsInfoText(features);
  features += " : ";
  AddCpuFeatures(features);
  features.Replace('\n', ' ');
  fprintf(out, "GUI CPU %s\nGUI FEATURES %s\n", cpu.Ptr(), features.Ptr());
  RINOK(gui.Emit("DEFAULT", {defaultThreads, defaultDict}))
  RINOK(gui.Emit("INFO", {gui.Dictionary, threads, required, ram}))
  if (mode == 2)
    return S_OK;
  if (required + (1u << 20) > limit)
    return E_OUTOFMEMORY;

  CObjectVector<CProperty> settings;
  CProperty mt, d;
  mt.Name = "mt";
  mt.Value.Add_UInt32(threads);
  settings.Add(mt);
  d.Name = 'd';
  d.Name.Add_UInt32((UInt32)(gui.Dictionary >> 10));
  d.Name.Add_Char('k');
  settings.Add(d);
  for (gui.Pass = 1; gui.Pass <= passes; gui.Pass++)
  {
    if (NConsoleClose::TestBreakSignal())
      return E_ABORT;
    RINOK(Bench(EXTERNAL_CODECS_LOC_VARS NULL, &gui, settings, 1, false,
        gui.Pass == 1 && mode == 1 ? &gui : NULL))
  }
  return S_OK;
}
}
#endif

struct CPrintBenchCallback Z7_final: public IBenchPrintCallback
{
  FILE *_file;

  void Print(const char *s) Z7_override;
  void NewLine() Z7_override;
  HRESULT CheckBreak() Z7_override;
};

void CPrintBenchCallback::Print(const char *s)
{
  fputs(s, _file);
}

void CPrintBenchCallback::NewLine()
{
  fputc('\n', _file);
}

HRESULT CPrintBenchCallback::CheckBreak()
{
  return NConsoleClose::TestBreakSignal() ? E_ABORT: S_OK;
}

HRESULT BenchCon(DECL_EXTERNAL_CODECS_LOC_VARS
    const CObjectVector<CProperty> &props, UInt32 numIterations, FILE *f)
{
  #ifdef __APPLE__
  FOR_VECTOR(i, props)
    if (props[i].Name.IsEqualTo_Ascii_NoCase("gui"))
      return RunGuiBench(EXTERNAL_CODECS_LOC_VARS props, numIterations, f);
  #endif
  CPrintBenchCallback callback;
  callback._file = f;
  return Bench(EXTERNAL_CODECS_LOC_VARS
      &callback, NULL, props, numIterations, true);
}
