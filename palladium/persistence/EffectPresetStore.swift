import Foundation
import Observation
import OSLog

/// 이펙트 프리셋(#72)을 앱 전체에 저장한다(환경설정과 같은 `UserDefaults`, JSON). 프로젝트 내용이 아니라 실행 취소·저장하지 않은 변경을 남기지 않는다.
@Observable
final class EffectPresetStore {
    static let shared = EffectPresetStore()

    /// 이름 오름차순.
    private(set) var presets: [EffectPreset] = []
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        presets = defaults.data(forKey: AppPreferences.effectPresetsKey)
            .flatMap { try? JSONDecoder().decode([StoredEffectPreset].self, from: $0) }?
            .map(\.preset) ?? []
        sort()
    }

    // MARK: - Commands

    /// 같은 이름(앞뒤 공백 무시)이 있으면 그 프리셋을 바꾸고, 없으면 더한다.
    func save(_ preset: EffectPreset) {
        var preset = preset
        preset.name = preset.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !preset.name.isEmpty, !preset.parts.isEmpty else { return }
        presets.removeAll { $0.name == preset.name }
        presets.append(preset)
        sort()
        write()
    }

    func delete(_ presetID: EffectPreset.ID) {
        presets.removeAll { $0.id == presetID }
        write()
    }

    private func sort() {
        presets.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private func write() {
        do {
            try defaults.set(JSONEncoder().encode(presets.map(StoredEffectPreset.init)), forKey: AppPreferences.effectPresetsKey)
        } catch {
            Logger.project.error("프리셋 저장 실패: \(error.localizedDescription, privacy: .public)")
        }
    }
}

/// 프리셋 저장 모양. 필터·크로마키·오디오 이펙트는 프로젝트 저장과 같은 모양을 쓴다.
private nonisolated struct StoredEffectPreset: Codable {
    struct Look: Codable {
        let brightness: Double
        let contrast: Double
        let saturation: Double
        let filters: [StoredFilter]
        let chromaKey: StoredChromaKey?
    }

    struct Transform: Codable {
        let centerX: Double
        let centerY: Double
        let scale: Double
        let opacity: Double
        let rotation: Double
    }

    let id: UUID
    let name: String
    let look: Look?
    let transform: Transform?
    let audioEffects: StoredAudioEffects?

    init(_ preset: EffectPreset) {
        id = preset.id
        name = preset.name
        look = preset.look.map { look in
            Look(
                brightness: look.colorAdjustment.brightness, contrast: look.colorAdjustment.contrast, saturation: look.colorAdjustment.saturation,
                filters: look.filters.map(StoredFilter.init), chromaKey: look.chromaKey.map(StoredChromaKey.init)
            )
        }
        transform = preset.transform.map {
            Transform(centerX: $0.centerX, centerY: $0.centerY, scale: $0.scale, opacity: $0.opacity, rotation: $0.rotation)
        }
        audioEffects = preset.audioEffects.map(StoredAudioEffects.init)
    }

    var preset: EffectPreset {
        EffectPreset(
            id: id,
            name: name,
            look: look.map { look in
                var adjustment = ColorAdjustment(brightness: look.brightness, contrast: look.contrast, saturation: look.saturation)
                adjustment.clamp()
                return VideoLook(colorAdjustment: adjustment, filters: look.filters.compactMap(\.filter), chromaKey: look.chromaKey?.chromaKey)
            },
            transform: transform.map {
                var transform = ClipTransform(centerX: $0.centerX, centerY: $0.centerY, scale: $0.scale, opacity: $0.opacity, rotation: $0.rotation)
                transform.clamp()
                return transform
            },
            audioEffects: audioEffects?.effects
        )
    }
}
