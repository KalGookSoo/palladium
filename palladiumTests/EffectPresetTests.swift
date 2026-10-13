import CoreMedia
import Foundation
@testable import palladium
import SwiftData
import Testing

struct EffectPresetTests {
    private func makeClip() throws -> Clip {
        try #require(Clip(assetID: UUID(), sourceRange: CMTimeRange(start: .zero, duration: CMTime(value: 10, timescale: 1)), timelineStart: .zero))
    }

    private func styledClip() throws -> Clip {
        var clip = try makeClip()
        clip.colorAdjustment = ColorAdjustment(brightness: 0.2, contrast: 1.3, saturation: 0)
        clip.filters = [VideoFilter(id: UUID(), kind: .vignette, intensity: 0.7)]
        clip.chromaKey = ChromaKey()
        clip.transform = ClipTransform(centerX: 0.8, centerY: 0.2, scale: 0.4, opacity: 0.9, rotation: 10)
        clip.audioEffects = AudioEffects(cutsLowRumble: true, reverb: 0.4, gain: -6)
        return clip
    }

    @Test("프리셋은 고른 부분만 담고, 적용하면 그 부분만 바꾼다")
    func capturesOnlyChosenParts() throws {
        let source = try styledClip()
        let preset = EffectPreset(name: "  룩  ", clip: source, parts: [.look])
        #expect(preset.parts == [.look])
        #expect(preset.transform == nil && preset.audioEffects == nil)

        var target = try makeClip()
        preset.apply(to: &target, kind: .video)
        #expect(target.colorAdjustment == source.colorAdjustment)
        #expect(target.filters == source.filters)
        #expect(target.chromaKey == source.chromaKey)
        #expect(target.transform == ClipTransform())
        #expect(target.audioEffects == AudioEffects())
    }

    @Test("클립 종류에 해당하는 부분만 들어간다 — 오디오 클립엔 오디오 이펙트만, 이미지 클립엔 영상 이펙트·트랜스폼만")
    func appliesByKind() throws {
        let source = try styledClip()
        let preset = EffectPreset(name: "전부", clip: source, parts: Set(EffectPresetPart.allCases))

        var audio = try makeClip()
        preset.apply(to: &audio, kind: .audio)
        #expect(audio.audioEffects == source.audioEffects)
        #expect(audio.colorAdjustment == ColorAdjustment())
        #expect(audio.transform == ClipTransform())

        var image = try makeClip()
        preset.apply(to: &image, kind: .image)
        #expect(image.audioEffects == AudioEffects())
        #expect(image.colorAdjustment == source.colorAdjustment)
        #expect(image.transform == source.transform)
    }

    @Test("트랜스폼을 넣으면 트랜스폼 키프레임은 지우고 음량 키프레임은 남긴다")
    func transformClearsTransformKeyframes() throws {
        let preset = try EffectPreset(name: "구석", clip: styledClip(), parts: [.transform])
        var target = try makeClip()
        target.animation.transform = [Keyframe(time: .zero, value: ClipTransform())]
        target.animation.volume = [Keyframe(time: .zero, value: 0.5)]

        preset.apply(to: &target, kind: .video)

        #expect(target.animation.transform.isEmpty)
        #expect(target.animation.volume.count == 1)
    }

    @MainActor
    @Test("저장소는 같은 이름이면 바꾸고, 이름순으로 두며, 다시 열어도 그대로이고, 빈 이름·빈 프리셋은 저장하지 않는다")
    func storeRoundTrip() throws {
        let suite = "EffectPresetTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let source = try styledClip()
        let store = EffectPresetStore(defaults: defaults)

        store.save(EffectPreset(name: "나", clip: source, parts: [.look]))
        store.save(EffectPreset(name: "가 ", clip: source, parts: Set(EffectPresetPart.allCases)))
        store.save(EffectPreset(name: "나", clip: source, parts: [.audioEffects]))
        store.save(EffectPreset(name: "  ", clip: source, parts: [.look]))
        store.save(EffectPreset(name: "빈", clip: source, parts: []))

        #expect(store.presets.map(\.name) == ["가", "나"])
        #expect(store.presets[1].parts == [.audioEffects])

        let reopened = EffectPresetStore(defaults: defaults)
        #expect(reopened.presets == store.presets)

        reopened.delete(reopened.presets[0].id)
        #expect(EffectPresetStore(defaults: defaults).presets.map(\.name) == ["나"])
    }

    @MainActor
    @Test("편집기는 고른 클립 모두에 종류에 맞게 한 번에 적용한다")
    func editorAppliesToSelection() throws {
        let container = try ModelContainer(
            for: ProjectRecord.self, ProjectBackupRecord.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        container.mainContext.autosaveEnabled = false
        let repository = SwiftDataProjectRepository(modelContext: container.mainContext)
        let created = try repository.createProject(named: "샘플")
        let sample = SampleData.project
        let project = try #require(Project(id: created.id, name: created.name, assets: sample.assets, folders: sample.folders, sequences: sample.sequences))
        let editor = ProjectEditor(project: project, repository: repository)
        let video = try #require(editor.currentSequence.tracks.first { $0.kind == .video }?.clips.first)
        let music = try #require(editor.currentSequence.tracks.first { $0.kind == .audio }?.clips.first)
        let preset = try EffectPreset(name: "전부", clip: styledClip(), parts: Set(EffectPresetPart.allCases))

        editor.applyEffectPreset(preset, to: [video.id, music.id])

        let updatedVideo = try #require(editor.currentSequence.clip(id: video.id))
        let updatedMusic = try #require(editor.currentSequence.clip(id: music.id))
        #expect(updatedVideo.colorAdjustment == preset.look?.colorAdjustment)
        #expect(updatedVideo.audioEffects == preset.audioEffects)
        #expect(updatedMusic.audioEffects == preset.audioEffects)
        #expect(updatedMusic.colorAdjustment == ColorAdjustment())
        #expect(updatedMusic.filters.isEmpty)
    }
}
