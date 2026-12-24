# 4. Microphone and level meter

Media/Capture/CameraCaptureManager.swift owns the audio input as part of the shared AVCaptureSession. It resolves the microphone ID and adds AVCaptureAudioDataOutput. One shared synchronizationClock makes the relationship between camera and voice explicit. There is no microphone monitoring output.

The delegate on the devices queue passes each signed 16-bit interleaved PCM sample and its converted time to FrameSynchronizer.audio. The input lock protects a maximum of 32 audio buffers. The render queue drains due samples in order. VideoWriter.append copies timing metadata while retaining the sample data. AVAssetWriter converts PCM to 48 kHz stereo AAC at a target 192 kbps.

## Meter

FrameSynchronizer.level reads the contiguous PCM region of a CMBlockBuffer. The pointer is borrowed only while the sample is alive. Swift reduce accumulates squared values. The mean power is converted to a normalized level covering approximately −60 dBFS through full scale. The most recent sample feeds the meter around ten times a second. RecordingManager coalesces outstanding meter updates. Recording still receives the due samples between updates.

## Debug

A zero meter can mean silence, an unexpected input format or an empty data buffer. Check the selected uniqueID and sample format. A missing sample stream triggers a startup timeout or an interruption after preview starts. For audio gaps, compare writer drops and timing differences. The native test exercises mono 44.1 kHz conversion using silence. A spoken recording is needed to judge loudness and sync.
