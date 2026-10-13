import CoreMedia
import SwiftUI

/// 프리미어 프로의 이펙트 컨트롤 패널처럼 타임라인에서 선택한 클립의 속성만 보여준다.
struct InspectorView: View {
    let clip: Clip?
    /// 선택한 클립이 참조하는 원본. 프로젝트에서 찾지 못하면 `nil`이다.
    let asset: MediaAsset?
    /// 여러 클립을 골랐으면 속성 대신 고른 개수를 보여준다.
    var selectedClipCount = 0
    /// `true`면 이름 칸에 포커스를 주고 `false`로 되돌린다(F2·우클릭 > 이름 변경).
    var isNameFocusRequested: Binding<Bool> = .constant(false)
    /// 여러 클립을 골랐을 때 이펙트 탭에 보일 값(고른 영상·이미지 클립 중 첫 클립). 그런 클립이 없으면 `nil`.
    var multipleSelectionAdjustment: ColorAdjustment?
    /// 고른 영상·이미지 클립 모두의 밝기·대비·채도(#61).
    var setColorAdjustment: (ColorAdjustment) -> Void = { _ in }
    /// 여러 클립을 골랐을 때 보일 필터 목록(#68, 고른 영상·이미지 클립 중 첫 클립).
    var multipleSelectionFilters: [VideoFilter] = []
    /// 고른 영상·이미지 클립 모두의 필터 목록(#68).
    var setFilters: ([VideoFilter]) -> Void = { _ in }
    /// 고른 영상·이미지 클립 모두의 크로마키(#70).
    var setChromaKey: (ChromaKey?) -> Void = { _ in }
    /// 클립 소리 이펙트(#74).
    var setAudioEffects: (Clip.ID, AudioEffects) -> Void = { _, _ in }
    /// 손떨림 보정(#71). 켜면 원본 분석을 시작한다.
    var setStabilization: (Clip.ID, ClipStabilization?) -> Void = { _, _ in }
    /// 저장한 프리셋을 고른 클립 모두에 적용한다(#72).
    var applyEffectPreset: (EffectPreset) -> Void = { _ in }
    /// 클립 별칭(#78). 비우면 원본 이름을 보여준다.
    var renameClip: (Clip.ID, String) -> Void = { _, _ in }
    /// 트림 탭에서 원본 시작·끝 지점을 입력했을 때.
    var setClipSource: (Clip.ID, CMTime, CMTime) -> Void = { _, _, _ in }
    var setTransform: (Clip.ID, ClipTransform) -> Void = { _, _ in }
    var setClipAudio: (Clip.ID, Double?, Bool) -> Void = { _, _, _ in }
    /// 재생 헤드 시각. 키프레임(#67)이 있으면 그 시각의 값을 보여주고 키프레임 버튼이 그 시각에 동작한다.
    var playheadTime = CMTime.zero
    var toggleKeyframe: (Clip.ID, AnimatedProperty) -> Void = { _, _ in }
    var setKeyframeInterpolation: (Clip.ID, AnimatedProperty, KeyframeInterpolation) -> Void = { _, _, _ in }
    var clearKeyframes: (Clip.ID, AnimatedProperty) -> Void = { _, _ in }
    /// 이전·다음 키프레임으로 재생 헤드를 옮긴다.
    var movePlayhead: (CMTime) -> Void = { _ in }
    /// 타이틀(#76) 글자·모양과 페이드 인·아웃.
    var setTitle: (Clip.ID, TitleText) -> Void = { _, _ in }
    var addFade: (Clip.ID) -> Void = { _ in }
    var setClipSpeed: (Clip.ID, Double) -> Void = { _, _ in }
    /// 고른 클립과 바로 앞 클립 사이 전환의 최대 길이. 맞닿은 앞 클립이 없으면 0이다.
    var maximumTransitionDuration = CMTime.zero
    var setTransition: (Clip.ID, ClipTransition?) -> Void = { _, _ in }
    var setAudioCrossfade: (Clip.ID, CMTime?) -> Void = { _, _ in }
    /// 영상 탭 크롭 섹션의 "클립 편집 열기…". 그 클립을 클립 편집 창의 크롭 탭으로 연다(#90).
    var openClipEditor: (Clip.ID) -> Void = { _ in }
    /// 자막 트랙에서 고른 자막. 있으면 클립 대신 자막 속성을 보여준다.
    var subtitle: Subtitle?
    var updateSubtitle: (Subtitle.ID, String, SubtitleStyle) -> Void = { _, _, _ in }
    /// 자막 위치(화면 비율 좌표, #82).
    var setSubtitlePosition: (Subtitle.ID, Double, Double) -> Void = { _, _, _ in }
    /// 합성 화면 크기(화면비 프리셋). 자막 위치가 실제로 보이는 자리를 계산하는 데 쓴다.
    var renderSize = SequenceComposer.renderSize(for: .landscape16x9)
    var setSubtitleRange: (Subtitle.ID, CMTime, CMTime) -> Void = { _, _, _ in }
    var deleteSubtitle: (Subtitle.ID) -> Void = { _ in }
    /// 마스크 레인에서 고른 마스크(#59).
    var mask: Mask?
    var updateMask: (Mask) -> Void = { _ in }
    var setMaskRange: (Mask.ID, CMTime, CMTime) -> Void = { _, _, _ in }
    var deleteMask: (Mask.ID) -> Void = { _ in }
    /// 사용자가 마지막으로 고른 탭. 고른 클립에 해당하지 않는 탭이면 클립 종류의 기본 탭을 보여준다(#90).
    @State private var chosenTab: InspectorTab = .video
    /// 해당하지 않는 탭을 직접 누른 클립. 그 클립에서만 빈 상태 안내를 보여준다.
    @State private var emptyTabClipID: Clip.ID?
    /// 영상 탭 섹션을 접고 편 상태. 클립을 바꿔도 유지한다.
    @State private var isCropExpanded = true
    @State private var isTransformExpanded = true
    @State private var isEffectExpanded = true
    @State private var isTransitionExpanded = true

    var body: some View {
        if let subtitle {
            SubtitleInspectorView(
                subtitle: subtitle,
                renderSize: renderSize,
                update: { text, style in updateSubtitle(subtitle.id, text, style) },
                setPosition: { centerX, centerY in setSubtitlePosition(subtitle.id, centerX, centerY) },
                setRange: { start, end in setSubtitleRange(subtitle.id, start, end) },
                delete: { deleteSubtitle(subtitle.id) }
            )
            .id(subtitle.id)
        } else if let mask {
            MaskInspectorView(
                mask: mask,
                update: updateMask,
                setRange: { start, end in setMaskRange(mask.id, start, end) },
                delete: { deleteMask(mask.id) }
            )
        } else if let clip {
            // 머리글·탭은 위에 고정하고, 탭 내용이 남은 높이를 채워 빈 상태 안내는 그 가운데에 놓는다(#87).
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top) {
                    InspectorHeader(clip: clip, asset: asset, isNameFocusRequested: isNameFocusRequested, rename: renameClip)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    EffectPresetMenu(sourceClip: clip, sourceKind: kind, apply: applyEffectPreset)
                }
                .padding()

                Picker("속성", selection: Binding(
                    get: { shownTab(for: clip) },
                    set: { tab in
                        chosenTab = tab
                        emptyTabClipID = tab.applies(to: kind) ? nil : clip.id
                    }
                )) {
                    ForEach(InspectorTab.allCases) { tab in
                        Text(tab.title).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                // segmented Picker는 기본적으로 내용 폭만 차지하므로, 인스펙터 폭을 가득 채우도록 늘린다.
                .frame(maxWidth: .infinity)
                .padding(.horizontal)

                tabContent(shownTab(for: clip), clip: clip)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxHeight: .infinity, alignment: .top)
        } else {
            if selectedClipCount > 1 {
                // 여러 클립은 색감을 맞출 수 있도록 이펙트만 보여준다(#61).
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading) {
                            Text("클립 \(selectedClipCount)개 선택")
                                .font(.headline)
                            Text("다른 속성을 보려면 클립을 하나만 선택하세요")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        EffectPresetMenu(apply: applyEffectPreset)
                    }
                    .padding()
                    Group {
                        if let multipleSelectionAdjustment {
                            Form {
                                Section("이펙트") {
                                    EffectInspectorView(adjustment: multipleSelectionAdjustment, appliesToMultipleClips: true, setAdjustment: setColorAdjustment)
                                    FilterInspectorView(filters: multipleSelectionFilters, setFilters: setFilters)
                                }
                            }
                            .formStyle(.grouped)
                        } else {
                            ContentUnavailableView("오디오 클립", systemImage: "waveform", description: Text("오디오 클립에는 영상 이펙트가 없습니다"))
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .frame(maxHeight: .infinity, alignment: .top)
            } else {
                ContentUnavailableView(
                    "선택한 클립 없음",
                    systemImage: "slider.horizontal.3",
                    description: Text("타임라인에서 클립·자막·마스크를 선택하세요")
                )
            }
        }
    }

    /// 사용자가 고른 탭이 이 클립에 해당하면 그 탭을, 아니면 클립 종류의 기본 탭을 보여준다.
    /// 해당하지 않는 탭을 이 클립에서 직접 눌렀으면 그 탭(빈 상태 안내)을 보여준다.
    private func shownTab(for clip: Clip) -> InspectorTab {
        if chosenTab.applies(to: kind) || emptyTabClipID == clip.id {
            return chosenTab
        }
        return kind == .audio ? .audio : .video
    }

    @ViewBuilder
    private func tabContent(_ tab: InspectorTab, clip: Clip) -> some View {
        switch tab {
        case .clip:
            Form {
                TrimInspectorView(
                    clip: clip,
                    sourceDuration: asset?.trimmableDuration,
                    setSource: { start, end in setClipSource(clip.id, start, end) },
                    setSpeed: kind == .image ? nil : { setClipSpeed(clip.id, $0) }
                )
            }
            .formStyle(.grouped)
        case .video:
            if kind == .audio {
                ContentUnavailableView("오디오 클립", systemImage: "waveform", description: Text("오디오 클립은 화면에 그리지 않습니다"))
            } else {
                videoTab(clip: clip)
            }
        case .audio:
            if kind == .image {
                ContentUnavailableView(
                    clip.isTitle ? "타이틀 클립" : "이미지 클립",
                    systemImage: clip.isTitle ? "textformat" : "photo",
                    description: Text(clip.isTitle ? "타이틀에는 소리가 없습니다" : "이미지 클립에는 소리가 없습니다")
                )
            } else {
                Form {
                    AudioInspectorView(clip: clip, volume: clip.volume(atTimeline: playheadTime)) { volume, isMuted in
                        setClipAudio(clip.id, volume, isMuted)
                    } keyframes: {
                        keyframeControls(clip: clip, property: .volume)
                    }
                    Section("이펙트") {
                        AudioEffectsInspectorView(effects: clip.audioEffects) { setAudioEffects(clip.id, $0) }
                    }
                    Section("크로스페이드") {
                        TransitionInspectorView(
                            part: .audio,
                            clip: clip,
                            maximumDuration: maximumTransitionDuration,
                            setTransition: { setTransition(clip.id, $0) },
                            setAudioCrossfade: { setAudioCrossfade(clip.id, $0) }
                        )
                    }
                }
                .formStyle(.grouped)
            }
        }
    }

    private func keyframeControls(clip: Clip, property: AnimatedProperty) -> some View {
        KeyframeControlsView(
            clip: clip,
            property: property,
            playheadTime: playheadTime,
            toggle: { toggleKeyframe(clip.id, property) },
            setInterpolation: { setKeyframeInterpolation(clip.id, property, $0) },
            clear: { clearKeyframes(clip.id, property) },
            movePlayhead: movePlayhead
        )
    }

    /// 화면에 보이는 종류. 타이틀(#76)은 원본이 없어 이미지처럼 다룬다(영상 탭만, 소리·속도 없음).
    private var kind: MediaKind? {
        clip?.isTitle == true ? .image : asset?.kind
    }

    /// 영상 탭: 크롭(읽기 요약)·트랜스폼·이펙트·영상 전환을 접을 수 있는 섹션으로 둔다.
    private func videoTab(clip: Clip) -> some View {
        Form {
            // 크롭은 클립 편집 창에서만 고친다. 이미지는 클립 편집 창을 열 수 없어 크롭이 없다.
            if asset?.kind == .video {
                Section("크롭", isExpanded: $isCropExpanded) {
                    Text(clip.crop.summary)
                        .monospacedDigit()
                    Button("클립 편집 열기…") { openClipEditor(clip.id) }
                        .help("클립 편집 창의 크롭 탭에서 화면을 잘라냅니다")
                }
            }
            if let title = clip.title {
                Section("타이틀") {
                    TitleInspectorView(title: title) { setTitle(clip.id, $0) }
                        .id(clip.id)
                }
            }
            Section("트랜스폼", isExpanded: $isTransformExpanded) {
                TransformInspectorView(transform: clip.transform(atTimeline: playheadTime)) { setTransform(clip.id, $0) }
                keyframeControls(clip: clip, property: .transform)
                Button("페이드 인·아웃 넣기") { addFade(clip.id) }
                    .disabled(!clip.animation.transform.isEmpty)
                    .help(clip.animation.transform.isEmpty
                        ? "처음 0.5초 동안 나타나고 끝 0.5초 동안 사라지는 불투명도 키프레임을 넣습니다"
                        : "트랜스폼 키프레임이 이미 있습니다. 키프레임을 모두 지운 뒤 넣을 수 있습니다")
            }
            Section("이펙트", isExpanded: $isEffectExpanded) {
                EffectInspectorView(adjustment: clip.colorAdjustment, setAdjustment: setColorAdjustment)
                FilterInspectorView(filters: clip.filters, setFilters: setFilters)
            }
            if let asset, asset.kind == .video {
                Section("손떨림 보정") {
                    StabilizationInspectorView(asset: asset, stabilization: clip.stabilization) { setStabilization(clip.id, $0) }
                }
            }
            Section("크로마키") {
                ChromaKeyInspectorView(chromaKey: clip.chromaKey, setChromaKey: setChromaKey)
            }
            Section("전환", isExpanded: $isTransitionExpanded) {
                TransitionInspectorView(
                    part: .video,
                    clip: clip,
                    maximumDuration: maximumTransitionDuration,
                    setTransition: { setTransition(clip.id, $0) },
                    setAudioCrossfade: { setAudioCrossfade(clip.id, $0) }
                )
            }
        }
        .formStyle(.grouped)
    }
}

/// 인스펙터 탭(#90). 매체별로 나눈다(Final Cut 인스펙터처럼). 새 속성은 새 탭이 아니라 이 탭들의 섹션으로 넣는다.
private enum InspectorTab: CaseIterable, Identifiable {
    /// 트림·재생 속도.
    case clip
    /// 크롭 요약·트랜스폼·이펙트·영상 전환.
    case video
    /// 음량·음소거·크로스페이드.
    case audio

    var id: Self {
        self
    }

    var title: String {
        switch self {
        case .clip: "클립"
        case .video: "영상"
        case .audio: "오디오"
        }
    }

    /// 이 종류의 클립에 보여줄 내용이 있는지. 오디오 클립에는 영상 탭이, 이미지 클립에는 오디오 탭이 해당하지 않는다.
    func applies(to kind: MediaKind?) -> Bool {
        switch self {
        case .clip: true
        case .video: kind != .audio
        case .audio: kind != .image
        }
    }
}

/// 맨 위 이름 칸에서 클립 별칭을 바꾼다. 비어 있으면 원본 이름이 흐리게 보이고, Return·다른 곳 누르기로 확정, Esc로 취소한다.
private struct InspectorHeader: View {
    let clip: Clip
    let asset: MediaAsset?
    @Binding var isNameFocusRequested: Bool
    let rename: (Clip.ID, String) -> Void
    @State private var nameText = ""
    @FocusState private var isNameFocused: Bool

    var body: some View {
        let durationText = Duration.seconds(clip.timelineDuration.seconds).formatted(.time(pattern: .minuteSecond))
        let assetName = clip.title.map { String($0.text.split(separator: "\n").first ?? "") } ?? asset?.name ?? "알 수 없는 원본"

        VStack(alignment: .leading) {
            TextField("클립 이름", text: $nameText, prompt: Text(assetName))
                .textFieldStyle(.plain)
                .font(.headline)
                .lineLimit(1)
                .focused($isNameFocused)
                .onSubmit { isNameFocused = false }
                .onExitCommand {
                    nameText = clip.name ?? ""
                    isNameFocused = false
                }
                // 다른 곳을 누르는 등 입력란에서 벗어나면 입력한 이름으로 확정한다(같으면 편집이 남지 않는다).
                .onChange(of: isNameFocused) { _, isFocused in
                    if !isFocused {
                        rename(clip.id, nameText)
                    }
                }
                .help("클립 이름 — 타임라인에서 쓰임새를 구분하는 별칭입니다. 비우면 원본 이름을 보여줍니다 (F2)")
            // 별칭이 있으면 원본 이름을 함께 보여준다.
            Text(clip.name == nil ? "\(kindTitle) 클립 · \(durationText)" : "원본: \(assetName) · \(kindTitle) 클립 · \(durationText)")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .monospacedDigit()
        }
        // 다른 클립을 고르거나 실행 취소로 별칭이 바뀌면 입력란도 따라간다.
        .onChange(of: clip.id, initial: true) { oldID, _ in
            // 입력하던 중 다른 클립을 고르면 입력한 이름은 원래 클립에 확정한다.
            if isNameFocused {
                rename(oldID, nameText)
            }
            nameText = clip.name ?? ""
        }
        .onChange(of: clip.name) { nameText = clip.name ?? "" }
        // 입력하던 중 선택이 풀려 머리말이 사라져도 입력한 이름을 확정한다.
        .onDisappear {
            if isNameFocused {
                rename(clip.id, nameText)
            }
        }
        .onChange(of: isNameFocusRequested, initial: true) {
            if isNameFocusRequested {
                isNameFocused = true
                isNameFocusRequested = false
            }
        }
    }

    private var kindTitle: String {
        if clip.isTitle {
            return "타이틀"
        }
        return switch asset?.kind {
        case .video: "영상"
        case .audio: "오디오"
        case .image: "이미지"
        case nil: "알 수 없는"
        }
    }
}

#Preview("클립 선택") {
    let clip = SampleData.videoTrack.clips[1]
    InspectorView(clip: clip, asset: SampleData.bRollVideo)
        .frame(width: 280, height: 500)
}

#Preview("선택 없음") {
    InspectorView(clip: nil, asset: nil)
        .frame(width: 280, height: 500)
}
