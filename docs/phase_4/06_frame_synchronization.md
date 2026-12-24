# 6. Aligning independent clocks

Media/Recording/FrameSynchronizer.swift uses CMClockGetHostTimeClock as the common timeline. Each producer passes its synchronizationClock to hostTime. CMSyncConvertTime translates the presentation timestamp. If no clock is exposed the code assumes a host-time timestamp. Separate zero points would lose the delay between first samples.

```mermaid
flowchart LR
  AV[AVCaptureSession clock] --> Convert[CMSyncConvertTime]
  SC[SCStream clock] --> Convert
  Convert --> Buffers[Bounded input buffers]
  Timer[Monotonic DispatchSourceTimer] --> Tick[Host time tick]
  Buffers --> Tick
  Tick --> Output[Render once and append due audio]
```

## Scheduling

run installs a timer on a serial queue. tick computes the index from elapsed host time rounded down at timescale 30. It waits two frame intervals to accommodate delivery latency. At 1.0 seconds the chosen index is 28. The output timestamp is epoch plus index/30. Missed indices are skipped. Recomputing from the epoch prevents callback scheduling errors from accumulating.

Swift tuples pair each buffer with its time. last(where:) selects the latest eligible image. Static screens keep their previous image while the camera advances. A short lock protects the arrays. Rendering and writing happen after unlocking. Audio retains its source timing relative to the writer start. The startup gate requires all three sources.

## Debug

Run RunnerTests.timing for rounding and long intervals. Clap on camera near the beginning and end of a longer recording. A constant offset suggests capture latency. A growing offset suggests incorrect clock conversion or sample loss. The debug A/V metric compares the latest submitted timestamps and cannot measure perceived lip sync.
