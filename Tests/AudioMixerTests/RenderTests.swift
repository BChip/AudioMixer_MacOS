import CoreAudio
import Testing
@testable import AudioMixer

struct RenderTests {
    private func callback(left: Int = 0, right: Int = 1) -> AudioDeviceIOBlock {
        let state = RenderState()
        state.gainBits.store(Float(1).bitPattern, ordering: .relaxed)
        return makeRenderProc(state, left: left, right: right)
    }

    /// Each layout entry is one HAL buffer's channel count. Samples within a buffer are interleaved.
    private func render(_ proc: AudioDeviceIOBlock, _ stereo: [Float],
                        layout: [Int] = [2], frames: Int? = nil) -> [Float] {
        let count = frames ?? stereo.count / 2
        var source = stereo
        var result = [Float](repeating: 0, count: layout.reduce(0, +) * count)
        result += [99, 99] // Detect writes past a short destination.
        source.withUnsafeMutableBufferPointer { src in
            var input = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(src, numberOfChannels: 2))
            result.withUnsafeMutableBufferPointer { dst in
                let output = AudioBufferList.allocate(maximumBuffers: layout.count)
                defer { output.unsafeMutablePointer.deallocate() }
                output.count = layout.count
                var offset = 0
                for (index, channels) in layout.enumerated() {
                    let end = offset + count * channels
                    output[index] = AudioBuffer(.init(rebasing: dst[offset..<end]), numberOfChannels: channels)
                    offset = end
                }
                var time = AudioTimeStamp()
                withUnsafePointer(to: &time) { proc($0, &input, $0, output.unsafeMutablePointer, $0) }
            }
        }
        #expect(result.suffix(2) == [99, 99])
        return Array(result.dropLast(2))
    }

    @Test(arguments: [Float(1), 0.99, 0])
    func muteKeepsAnActiveTapEvenFromPassthrough(volume: Float) throws {
        let device = AudioDevice(id: 1, uid: "speakers", name: "Speakers", transport: 0)
        var app = MixerApp(id: "test", name: "Test", processes: [10], playing: true, recording: false)
        var setting = MixSetting(volume: volume)
        func plan() -> TapSpec? {
            TapSpec.plan(apps: [app], settings: [app.id: setting], outputs: [device],
                         current: device, permission: .granted)[app.id]
        }

        let original = plan()
        if volume == 1 {
            #expect(original == nil)
        } else {
            #expect(original?.activeOutputUID == device.uid)
        }
        setting.muted = true
        let muted = try #require(plan())
        #expect(muted.activeOutputUID == device.uid)
        let state = RenderState()
        state.gainBits.store(muted.gain.bitPattern, ordering: .relaxed)
        let proc = makeRenderProc(state, left: 0, right: 1)
        #expect(render(proc, [1, -1, 1, -1]) == [0, 0, 0, 0])

        app.playing = false
        #expect(plan()?.activeOutputUID == nil)
        app.playing = true
        #expect(plan() == muted)
        setting.muted = false
        #expect(plan() == original)
    }

    @Test func smoothsGainChangesOverOneBuffer() {
        let state = RenderState()
        let proc = makeRenderProc(state, left: 0, right: 1)
        let input: [Float] = [1, -1, 1, -1]
        state.gainBits.store(Float(0.5).bitPattern, ordering: .relaxed)
        #expect(render(proc, input) == [0.25, -0.25, 0.5, -0.5])
        #expect(render(proc, input) == [0.5, -0.5, 0.5, -0.5])
        state.gainBits.store(0, ordering: .relaxed)
        #expect(render(proc, input) == [0.25, -0.25, 0, 0])
        #expect(render(proc, input) == [0, 0, 0, 0])
    }

    @Test func mixesMonoAndRoutesPreferredChannels() {
        #expect(render(callback(), [1, -0.5], layout: [1]) == [0.25])
        #expect(render(callback(left: 3, right: 1), [1, -1], layout: [4]) == [0, -1, 0, 1])
        #expect(render(callback(), [1, -1, 1, -1], layout: [1, 1]) == [0.5, 1, -0.5, -1])
    }

    @Test func fallsBackToStereoForInvalidPairs() {
        #expect(render(callback(left: 1, right: 1), [1, -1]) == [1, -1])
        #expect(render(callback(left: 3, right: 2), [1, -1]) == [1, -1])
    }

    @Test func respectsBothFrameCounts() {
        let proc = callback()
        _ = render(proc, [0, 0]) // Finish the initial gain ramp.
        #expect(render(proc, [1, -1, 1, -1], frames: 1) == [1, -1])
        #expect(render(proc, [1, -1], frames: 2) == [1, -1, 0, 0])
    }

    @Test func accessCheckRequiresRealSignalAndNeverReplaysIt() {
        let check = SignalCheck()
        let proc = check.callback
        #expect(render(proc, [0, 0, -0.0, 0]) == [0, 0, 0, 0])
        #expect(render(proc, [.nan, .infinity]) == [0, 0])
        #expect(!check.detected)
        #expect(render(proc, [0, -0.125]) == [0, 0])
        #expect(check.detected)
        #expect(render(proc, [0, 0]) == [0, 0])
        #expect(check.detected)
    }
}
