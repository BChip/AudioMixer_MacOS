// Measure the live mixer's steady-gain path with synthetic buffers. No audio devices are opened.
import CoreAudio
import Foundation
import Synchronization

@inline(never)
func measure(_ proc: AudioDeviceIOBlock, input: UnsafePointer<AudioBufferList>,
             output: UnsafeMutablePointer<AudioBufferList>, time: UnsafePointer<AudioTimeStamp>,
             count: Int) -> Double {
    let start = clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)
    for _ in 0..<count { proc(time, input, time, output, time) }
    let elapsed = clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID) - start
    return Double(elapsed) / Double(count) / 1_000
}

let state = RenderState()
state.gainBits.store(Float(0.5).bitPattern, ordering: .relaxed)
let proc = makeRenderProc(state, left: 0, right: 1)
var source = (0..<1024).map { Float($0 % 37 - 18) / 20 }
var output = [Float](repeating: 0, count: source.count)
var elapsed = [Double]()
source.withUnsafeMutableBufferPointer { src in
    output.withUnsafeMutableBufferPointer { dst in
        var input = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(src, numberOfChannels: 2))
        var result = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(dst, numberOfChannels: 2))
        var stamp = AudioTimeStamp()
        withUnsafePointer(to: &stamp) { time in
            _ = measure(proc, input: &input, output: &result, time: time, count: 10_000)
            for _ in 0..<5 {
                elapsed.append(measure(proc, input: &input, output: &result, time: time, count: 300_000))
                precondition(zip(src, dst).allSatisfy { $0 * 0.5 == $1 })
            }
        }
    }
}
print("CPU time per 512-frame stereo buffer (µs)", elapsed)
print("Median (µs)", elapsed.sorted()[2])
