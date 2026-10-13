import SwiftUI

/// 앱 전역 설정의 저장 키. 값은 `UserDefaults`에 두어 앱을 다시 켜도 유지된다.
enum AppPreferences {
    static let backupIntervalSecondsKey = "backupIntervalSeconds"
    static let defaultAspectRatioKey = "defaultAspectRatio"
    static let proxyThresholdKey = "proxyThreshold"
    static let exportCodecKey = "exportCodec"
    static let exportResolutionKey = "exportResolution"
    /// 내보내기 화질 단계와 직접 입력한 Mbit/s(#77).
    static let exportQualityKey = "exportQuality"
    static let exportCustomMbpsKey = "exportCustomMbps"
    /// 내보내기 저장 창을 만드는 중이라는 표시(#130). 만들다 앱이 멈추면 남아, 다음 내보내기에서 저장 창 대신 동영상 폴더를 권한다.
    static let exportPanelPendingKey = "exportPanelPending"
    static let timelineShowsFilmstripKey = "timelineShowsFilmstrip"
    static let timelineShowsWaveformKey = "timelineShowsWaveform"
    /// 미디어 패널에서 접어 둔 폴더 ID들(#93). 프로젝트 내용이 아니라 보기 상태라 저장하지 않은 변경·실행 취소를 남기지 않는다.
    static let collapsedMediaFoldersKey = "collapsedMediaFolders"
    /// 이펙트 프리셋(#72, JSON). 앱 전체에서 쓴다.
    static let effectPresetsKey = "effectPresets"
}

/// palladium > 설정…(⌘,)에서 여는 환경설정 창. 바꾸면 바로 저장된다(별도 저장 버튼 없음).
struct SettingsView: View {
    @AppStorage(AppPreferences.backupIntervalSecondsKey) private var backupIntervalSeconds = Int(BackupPolicy.defaultInterval.components.seconds)
    @AppStorage(AppPreferences.defaultAspectRatioKey) private var defaultAspectRatio = AspectRatioPreset.landscape16x9
    @AppStorage(AppPreferences.proxyThresholdKey) private var proxyThreshold = ProxyThreshold.defaultValue

    var body: some View {
        Form {
            Section {
                Picker("새 편집 창의 화면비", selection: $defaultAspectRatio) {
                    ForEach(AspectRatioPreset.allCases) { preset in
                        Text("\(preset.widthRatio):\(preset.heightRatio)").tag(preset)
                    }
                }
            } footer: {
                Text("편집 창을 열 때 툴바의 화면비가 이 값으로 시작합니다. 내보내기는 툴바에서 고른 화면비로 합니다.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section {
                ExportOptionsView()
            } header: {
                Text("내보내기")
            } footer: {
                Text("MP4로 내보냅니다. 프레임레이트는 원본 영상을 따르고(최대 60fps), 해상도 \"원본과 같게\"는 시퀀스에 쓰인 가장 큰 영상의 해상도(최대 4K), 화질 \"원본과 비슷하게\"는 가장 높은 원본 데이터율입니다. 내보낼 때 고른 값이 여기에 남습니다.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section {
                Picker("프록시 자동 생성", selection: $proxyThreshold) {
                    ForEach(ProxyThreshold.allCases, id: \.self) { threshold in
                        Text(threshold.title).tag(threshold)
                    }
                }
            } footer: {
                Text("이 해상도 이상인 영상을 가져오면 미리보기용 1080p 대체 파일(프록시)을 만들어 재생이 끊기지 않게 합니다. 내보내기는 항상 원본으로 합니다.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section {
                Picker("저장하지 않은 변경 백업 간격", selection: $backupIntervalSeconds) {
                    ForEach(BackupPolicy.intervalChoicesInSeconds, id: \.self) { seconds in
                        Text(Duration.seconds(seconds).formatted(.units(allowed: [.minutes, .seconds], width: .wide))).tag(seconds)
                    }
                }
            } footer: {
                Text("저장하지 않은 변경을 이 간격마다 백업해, 앱이 비정상 종료돼도 다시 열 때 복구할 수 있습니다. 열려 있는 프로젝트에는 다음 백업부터 반영됩니다.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
    }
}

#Preview {
    SettingsView()
}
