import Foundation

/// 클립에 맞춘 설정을 이름 붙여 저장해 다른 클립에 다시 쓰는 프리셋(#72). 프로젝트가 아니라 앱 전체에 저장한다.
/// 담는 부분은 저장할 때 고르고, 담지 않은 부분(`nil`)은 적용해도 클립 값을 바꾸지 않는다.
nonisolated struct EffectPreset: Identifiable {
    let id: UUID
    var name: String
    /// 영상 이펙트(색보정·필터·크로마키).
    var look: VideoLook?
    /// 위치·크기·회전·불투명도(고정 값).
    var transform: ClipTransform?
    /// 소리 이펙트(EQ·잔향·게이트·게인).
    var audioEffects: AudioEffects?
}

/// 영상 탭 이펙트 묶음. 함께 맞춰 쓰는 일이 많아 프리셋에서는 한 덩어리로 담는다.
nonisolated struct VideoLook {
    var colorAdjustment = ColorAdjustment()
    var filters: [VideoFilter] = []
    var chromaKey: ChromaKey?
}

/// 프리셋에 담을 수 있는 부분.
nonisolated enum EffectPresetPart: CaseIterable {
    case look
    case transform
    case audioEffects
}

nonisolated extension EffectPreset: Equatable {}
nonisolated extension VideoLook: Equatable {}

// MARK: - Queries

nonisolated extension EffectPresetPart {
    var title: String {
        switch self {
        case .look: "영상 이펙트(색보정·필터·크로마키)"
        case .transform: "트랜스폼(위치·크기·회전·불투명도)"
        case .audioEffects: "오디오 이펙트"
        }
    }

    /// 이 종류의 클립에 해당하는지. 영상 이펙트·트랜스폼은 화면이 있는 클립(영상·이미지·타이틀), 오디오 이펙트는 소리가 있는 클립(영상·오디오).
    func applies(to kind: MediaKind?) -> Bool {
        switch self {
        case .look, .transform: kind == .video || kind == .image
        case .audioEffects: kind == .video || kind == .audio
        }
    }
}

nonisolated extension EffectPreset {
    /// `clip`의 지금 값 중 `parts`만 담는다. 트랜스폼은 키프레임이 아니라 고정 값을 담는다.
    init(id: UUID = UUID(), name: String, clip: Clip, parts: Set<EffectPresetPart>) {
        self.id = id
        self.name = name
        if parts.contains(.look) {
            look = VideoLook(colorAdjustment: clip.colorAdjustment, filters: clip.filters, chromaKey: clip.chromaKey)
        }
        if parts.contains(.transform) {
            transform = clip.transform
        }
        if parts.contains(.audioEffects) {
            audioEffects = clip.audioEffects
        }
    }

    var parts: Set<EffectPresetPart> {
        var parts: Set<EffectPresetPart> = []
        if look != nil {
            parts.insert(.look)
        }
        if transform != nil {
            parts.insert(.transform)
        }
        if audioEffects != nil {
            parts.insert(.audioEffects)
        }
        return parts
    }

    /// 담은 부분 중 `kind` 클립에 해당하는 것만 덮어쓴다. 트랜스폼을 넣으면 트랜스폼 키프레임은 지운다(남기면 고정 값이 보이지 않는다).
    func apply(to clip: inout Clip, kind: MediaKind?) {
        if let look, EffectPresetPart.look.applies(to: kind) {
            clip.colorAdjustment = look.colorAdjustment
            clip.filters = look.filters
            clip.chromaKey = look.chromaKey
        }
        if let transform, EffectPresetPart.transform.applies(to: kind) {
            clip.transform = transform
            clip.animation.transform = []
        }
        if let audioEffects, EffectPresetPart.audioEffects.applies(to: kind) {
            clip.audioEffects = audioEffects
        }
    }
}
