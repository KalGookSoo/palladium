import SwiftUI

/// 인스펙터 머리의 프리셋 메뉴(#72). 클립 하나를 골랐으면 그 설정을 프리셋으로 저장하고, 저장한 프리셋을 고른 클립 모두에 적용한다.
struct EffectPresetMenu: View {
    /// 저장할 클립과 그 종류. 여러 클립을 골랐으면 `nil`이라 저장할 수 없다.
    var sourceClip: Clip?
    var sourceKind: MediaKind?
    let apply: (EffectPreset) -> Void
    @State private var isSaving = false
    @State private var deletingPreset: EffectPreset?

    var body: some View {
        let presets = EffectPresetStore.shared.presets
        Menu {
            Button("프리셋으로 저장…") { isSaving = true }
                .disabled(sourceClip == nil)
            if !presets.isEmpty {
                Section("적용") {
                    ForEach(presets) { preset in
                        Button(preset.name) { apply(preset) }
                    }
                }
                Divider()
                Menu("프리셋 지우기") {
                    ForEach(presets) { preset in
                        Button(preset.name) { deletingPreset = preset }
                    }
                }
            }
        } label: {
            Label("프리셋", systemImage: "square.stack.3d.up")
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("프리셋 — 이 클립의 이펙트·트랜스폼을 저장하거나, 저장한 프리셋을 고른 클립 모두에 적용합니다")
        .sheet(isPresented: $isSaving) {
            if let sourceClip {
                EffectPresetSaveSheet(clip: sourceClip, kind: sourceKind)
            }
        }
        .alert(
            "프리셋 \"\(deletingPreset?.name ?? "")\"을 지울까요?",
            isPresented: Binding(get: { deletingPreset != nil }, set: {
                if !$0 {
                    deletingPreset = nil
                }
            }),
            presenting: deletingPreset
        ) { preset in
            Button("지우기", role: .destructive) { EffectPresetStore.shared.delete(preset.id) }
            Button("취소", role: .cancel) {}
        } message: { _ in
            Text("이미 적용한 클립은 그대로입니다. 지운 프리셋은 되돌릴 수 없습니다.")
        }
    }
}

/// 이름과 담을 부분을 정해 프리셋으로 저장한다. 이 클립에 해당하는 부분만 고를 수 있다.
private struct EffectPresetSaveSheet: View {
    let clip: Clip
    let kind: MediaKind?
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var parts: Set<EffectPresetPart> = []

    var body: some View {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let isReplacing = EffectPresetStore.shared.presets.contains { $0.name == trimmedName }
        VStack(alignment: .leading, spacing: 12) {
            Text("프리셋으로 저장")
                .font(.headline)
            TextField("프리셋 이름", text: $name)
                .textFieldStyle(.roundedBorder)
            ForEach(applicableParts, id: \.self) { part in
                Toggle(part.title, isOn: Binding(
                    get: { parts.contains(part) },
                    set: { isOn in
                        if isOn {
                            parts.insert(part)
                        } else {
                            parts.remove(part)
                        }
                    }
                ))
            }
            Text(isReplacing ? "같은 이름의 프리셋을 이 설정으로 바꿉니다." : "담은 부분만 적용할 클립에 들어갑니다. 트랜스폼을 넣으면 트랜스폼 키프레임은 지워집니다.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("취소", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(isReplacing ? "바꾸기" : "저장") {
                    EffectPresetStore.shared.save(EffectPreset(name: trimmedName, clip: clip, parts: parts))
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(trimmedName.isEmpty || parts.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 360)
        .onAppear {
            // 이펙트는 기본으로 담고, 트랜스폼(화면 위치)은 원할 때만 담는다.
            parts = Set(applicableParts.filter { $0 != .transform })
        }
    }

    private var applicableParts: [EffectPresetPart] {
        EffectPresetPart.allCases.filter { $0.applies(to: kind) }
    }
}
