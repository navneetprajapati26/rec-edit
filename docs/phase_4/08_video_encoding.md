# 8. A playable working movie

Media/Recording/VideoWriter.swift owns AVAssetWriter, two real-time inputs and a pixel buffer adaptor. Its initializer creates a timestamped MOV under Application Support/FrameCast/Recordings in the sandbox. The UUID suffix separates recordings started during the same second. Use Reveal in Finder to see the actual path.

The video settings request H.264 at 14 Mbps, 1920 × 1080, 30 FPS and Rec.709 tags. AVFoundation selects the available encoder. The audio settings request 48 kHz stereo AAC at 192 kbps. The macOS 14-compatible adaptor accepts the compositor's existing buffers.

## Data flow

FrameSynchronizer.record creates the writer on the render queue, starts writing and starts a session at one host timestamp. The two append overloads accept a CVPixelBuffer or CMSampleBuffer. Swift chooses the overload from the argument type. The audio path copies sample timing metadata and preserves the source sample interval. Both paths discard pre-start and out-of-order samples. isReadyForMoreMediaData protects the queue against a slow encoder.

stop detaches the writer on that queue before finish marks both inputs finished. The asynchronous finishWriting call waits for container metadata. AVURLAsset must then report positive duration, playability, video and audio tracks before Flutter gets a result.

## Debug

Inspect writer.status and writer.error for disk or encoder failures. A very short take can end before both inputs have data. A writer stalled for over five seconds triggers an interruption. Inspect debug drop counts under load. Earlier recordings are retained. An unsuccessful write may leave a partial file. The native encodeAndReadBack test creates and removes only its own temporary movie.
