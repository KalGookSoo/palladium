import CoreMedia
import Foundation

nonisolated struct Project {
    let id: UUID
    var name: String
    var assets: [MediaAsset]
    var folders: [MediaFolder]
    var sequences: [EditSequence]

    init?(id: UUID = UUID(), name: String, assets: [MediaAsset], folders: [MediaFolder] = [], sequences: [EditSequence]) {
        guard !sequences.isEmpty else { return nil }
        self.id = id
        self.name = name
        self.assets = assets
        self.folders = folders
        self.sequences = sequences
    }
}

// MARK: - Factories

nonisolated extension Project {
    static let untitledName = "제목 없는 프로젝트"

    /// 이름이 비어 있거나 공백뿐이면 `untitledName`을 쓴다.
    static func makeNew(id: UUID = UUID(), name: String) -> Project {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let firstSequence = EditSequence(id: UUID(), name: "시퀀스 1", tracks: [])
        guard let project = Project(
            id: id,
            name: trimmedName.isEmpty ? untitledName : trimmedName,
            assets: [],
            sequences: [firstSequence]
        ) else {
            preconditionFailure("시퀀스를 하나 넘겼으므로 Project 생성은 실패할 수 없다")
        }
        return project
    }
}

// MARK: - Queries

nonisolated extension Project {
    /// 폴더 안 원본을 이름 오름차순으로(Finder처럼 숫자는 크기대로, "2" < "10"). 프로젝트에 없는 원본을 가리키는 ID는 건너뛴다.
    func assets(in folder: MediaFolder) -> [MediaAsset] {
        folder.assetIDs.compactMap { assetID in
            assets.first { $0.id == assetID }
        }
        .sorted(by: Self.isOrderedByName)
    }

    /// 어느 폴더에도 없는 원본을 이름 오름차순으로.
    var unfiledAssets: [MediaAsset] {
        let filedAssetIDs = Set(folders.flatMap(\.assetIDs))
        return assets.filter { !filedAssetIDs.contains($0.id) }.sorted(by: Self.isOrderedByName)
    }

    /// 미디어 패널에 보이는 폴더 순서(이름 오름차순).
    var foldersByName: [MediaFolder] {
        folders.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// `parentID` 폴더 바로 안의 폴더(#93, `nil`이면 맨 위 단계)를 이름 오름차순으로.
    func subfolders(of parentID: MediaFolder.ID?) -> [MediaFolder] {
        foldersByName.filter { $0.parentID == parentID }
    }

    /// 미디어 패널 트리를 위에서부터 펼친 순서. 폴더마다 하위 폴더를 먼저, 각각 이름순이다. 깊이는 맨 위가 0.
    var folderTree: [(folder: MediaFolder, depth: Int)] {
        func walk(_ parentID: MediaFolder.ID?, depth: Int) -> [(folder: MediaFolder, depth: Int)] {
            subfolders(of: parentID).flatMap { [($0, depth)] + walk($0.id, depth: depth + 1) }
        }
        return walk(nil, depth: 0)
    }

    /// 가장 깊은 폴더의 깊이(맨 위 폴더가 1, 폴더가 없으면 0). 사이드바 최대 폭을 정하는 데 쓴다.
    var maximumFolderDepth: Int {
        folderTree.map { $0.depth + 1 }.max() ?? 0
    }

    /// 미디어 패널 목록에 보이는 원본 순서(폴더 트리를 펼친 순서 + 맨 위 원본).
    var assetListOrder: [MediaAsset.ID] {
        folderTree.flatMap { assets(in: $0.folder).map(\.id) } + unfiledAssets.map(\.id)
    }

    /// "촬영본 / 1일차"처럼 맨 위부터 이 폴더까지의 이름.
    func folderPath(_ folderID: MediaFolder.ID) -> String {
        ancestors(of: folderID).reversed().map(\.name).joined(separator: " / ")
    }

    /// `folderID` 자신부터 맨 위까지 담은 폴더들(자신 포함). 고리가 생겨도 멈춘다.
    private func ancestors(of folderID: MediaFolder.ID) -> [MediaFolder] {
        var result: [MediaFolder] = []
        var current = folders.first { $0.id == folderID }
        while let folder = current, !result.contains(where: { $0.id == folder.id }) {
            result.append(folder)
            current = folder.parentID.flatMap { parentID in folders.first { $0.id == parentID } }
        }
        return result
    }

    /// 원본이 든 폴더와 그 위 폴더들(#93). 맨 위 원본이면 빈 배열. "미디어 패널에서 원본 보기"가 접힌 폴더를 펼치는 데 쓴다.
    func folderIDs(containing assetID: MediaAsset.ID) -> [MediaFolder.ID] {
        guard let folder = folders.first(where: { $0.assetIDs.contains(assetID) }) else { return [] }
        return ancestors(of: folder.id).map(\.id)
    }

    /// `folderID`가 `ancestorID` 자신이거나 그 아래에 있는지.
    func isFolder(_ folderID: MediaFolder.ID, inside ancestorID: MediaFolder.ID) -> Bool {
        ancestors(of: folderID).contains { $0.id == ancestorID }
    }

    /// `folderID`와 그 아래 어딘가에 거르기에 맞는 원본이 있는지(검색 중 보일 폴더를 고른다).
    func folderContainsAsset(_ folderID: MediaFolder.ID, matching matches: (MediaAsset) -> Bool) -> Bool {
        folders.contains { folder in
            isFolder(folder.id, inside: folderID) && assets(in: folder).contains(where: matches)
        }
    }

    private static func isOrderedByName(_ lhs: MediaAsset, _ rhs: MediaAsset) -> Bool {
        lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
    }

    func summary(createdAt: Date, modifiedAt: Date) -> ProjectSummary {
        ProjectSummary(
            id: id,
            name: name,
            createdAt: createdAt,
            modifiedAt: modifiedAt,
            assetCount: assets.count,
            sequenceCount: sequences.count
        )
    }
}

// MARK: - Commands

nonisolated extension Project {
    /// 빈 시퀀스를 끝에 추가한다. 이름이 비어 있으면 "시퀀스 N"(N은 추가 후 개수)으로 짓는다. 원본은 모든 시퀀스가 함께 쓴다.
    @discardableResult
    mutating func addSequence(named name: String) -> EditSequence.ID {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let sequence = EditSequence(id: UUID(), name: trimmedName.isEmpty ? "시퀀스 \(sequences.count + 1)" : trimmedName, tracks: [])
        sequences.append(sequence)
        return sequence.id
    }

    /// 앞뒤 공백을 빼고, 비어 있으면 바꾸지 않는다.
    /// 프로젝트 이름을 바꾼다(#132). 앞뒤 공백은 빼고, 비어 있으면 바꾸지 않는다.
    mutating func rename(to newName: String) {
        let trimmedName = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedName.isEmpty {
            name = trimmedName
        }
    }

    mutating func renameSequence(_ sequenceID: EditSequence.ID, to newName: String) {
        let trimmedName = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty, let index = sequences.firstIndex(where: { $0.id == sequenceID }) else { return }
        sequences[index].name = trimmedName
    }

    /// 미디어 패널에 빈 폴더를 추가한다. 이름이 비어 있으면 "새 폴더". `parentID` 폴더 안에 만들고(#93), 없는 폴더면 맨 위에 만든다.
    @discardableResult
    mutating func addFolder(named name: String, in parentID: MediaFolder.ID? = nil) -> MediaFolder.ID {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let parent = parentID.flatMap { parentID in folders.first { $0.id == parentID }?.id }
        let folder = MediaFolder(id: UUID(), name: trimmedName.isEmpty ? "새 폴더" : trimmedName, assetIDs: [], parentID: parent)
        folders.append(folder)
        return folder.id
    }

    /// 폴더를 다른 폴더 안(`nil`이면 맨 위)으로 옮긴다(#93). 자기 자신이나 자기 아래 폴더로는 옮기지 않는다. 옮겼으면 `true`.
    @discardableResult
    mutating func moveFolder(_ folderID: MediaFolder.ID, into parentID: MediaFolder.ID?) -> Bool {
        guard let index = folders.firstIndex(where: { $0.id == folderID }), folders[index].parentID != parentID else { return false }
        if let parentID {
            guard folders.contains(where: { $0.id == parentID }), !isFolder(parentID, inside: folderID) else { return false }
        }
        folders[index].parentID = parentID
        return true
    }

    /// 앞뒤 공백을 빼고, 비어 있으면 바꾸지 않는다.
    mutating func renameFolder(_ folderID: MediaFolder.ID, to newName: String) {
        let trimmedName = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty, let index = folders.firstIndex(where: { $0.id == folderID }) else { return }
        folders[index].name = trimmedName
    }

    /// 폴더만 지운다. 안에 있던 원본과 하위 폴더는 한 단계 위로 올라간다(#93, 맨 위 폴더면 맨 위로).
    mutating func deleteFolder(_ folderID: MediaFolder.ID) {
        guard let folder = folders.first(where: { $0.id == folderID }) else { return }
        for index in folders.indices where folders[index].parentID == folderID {
            folders[index].parentID = folder.parentID
        }
        if let parentID = folder.parentID, let parentIndex = folders.firstIndex(where: { $0.id == parentID }) {
            folders[parentIndex].assetIDs.append(contentsOf: folder.assetIDs)
        }
        folders.removeAll { $0.id == folderID }
    }

    /// 원본을 폴더로 옮긴다. 원본은 한 폴더에만 속하므로 다른 폴더에서는 빠진다. `folderID`가 `nil`이면 맨 위(폴더 밖)로 뺀다.
    /// `beforeAssetID`가 같은 폴더에 있으면 그 앞에, 아니면 폴더 끝에 넣는다(폴더 안 순서 바꾸기에도 쓴다).
    mutating func moveAssets(_ assetIDs: [MediaAsset.ID], toFolder folderID: MediaFolder.ID?, before beforeAssetID: MediaAsset.ID? = nil) {
        // 여러 줄을 함께 끌면 줄마다 같은 원본 목록이 와서 ID가 겹친다(#86). 처음 나온 순서로 하나씩만 옮긴다.
        var seen = Set<MediaAsset.ID>()
        let movingIDs = assetIDs.filter { assetID in assets.contains { $0.id == assetID } && seen.insert(assetID).inserted }
        for index in folders.indices {
            folders[index].assetIDs.removeAll { movingIDs.contains($0) }
        }
        guard let folderID, let folderIndex = folders.firstIndex(where: { $0.id == folderID }) else { return }
        let insertIndex = beforeAssetID.flatMap { folders[folderIndex].assetIDs.firstIndex(of: $0) } ?? folders[folderIndex].assetIDs.endIndex
        folders[folderIndex].assetIDs.insert(contentsOf: movingIDs, at: insertIndex)
    }

    /// 파생 항목이 쓰는 구간을 바꾼다(#81, 클립 편집 창의 "적용"). 원본 범위 안으로 맞추고, 원본 전체가 되면 구간을 없앤다.
    /// `excluded`(#99)는 그 구간에서 뺄 구간들이다. 남은 구간들을 감싸는 구간과 그 안의 빈 곳으로 정리해 저장하고(양 끝을 뺐으면 구간이 줄어든다),
    /// 남는 구간이 없으면 바꾸지 않는다. `crop`이 있으면 크롭(#85)도 범위로 맞춰 함께 바꾼다. 원본 항목(파생이 아닌 항목)은 바꾸지 않는다.
    mutating func setUsedRange(_ range: CMTimeRange, excluded: [CMTimeRange] = [], crop: ClipCrop? = nil, for assetID: MediaAsset.ID) {
        guard let index = assets.firstIndex(where: { $0.id == assetID }), assets[index].isDerived, assets[index].isTrimmable else { return }
        let duration = assets[index].duration
        let clamped = TrimRange.clamped(start: range.start, end: range.end, sourceDuration: duration)
        guard let (hull, gaps) = RangeExclusion.hullAndGaps(of: RangeExclusion.kept(bounds: clamped, excluded: excluded)) else { return }
        assets[index].usedRange = hull.start == .zero && hull.end == duration ? nil : hull
        assets[index].excludedRanges = gaps
        if var crop {
            crop.clamp()
            assets[index].crop = crop
        }
    }

    /// 파생 항목 이름: 처음 원본 이름에 구간을 붙인다(예: "윈드밀1 (0:02.0–0:07.0).mov"). 같은 이름이 있으면 파일 저장처럼 " (1)"·" (2)"…를 붙인다.
    /// 파생 항목에서 또 만들어도 처음 원본 이름을 기준으로 해 이름이 겹겹이 쌓이지 않는다.
    func derivedAssetName(from source: MediaAsset, range: CMTimeRange) -> String {
        let rootName = assets.first { $0.id == source.mediaKey }?.name ?? source.name
        let stem = (rootName as NSString).deletingPathExtension
        let pathExtension = (rootName as NSString).pathExtension
        let suffix = pathExtension.isEmpty ? "" : ".\(pathExtension)"
        let label = TimelineScale(pointsPerSecond: 40)
        let base = "\(stem) (\(label.timeLabel(for: range.start))–\(label.timeLabel(for: range.end)))"
        let names = Set(assets.map(\.name))
        var candidate = base + suffix
        var number = 1
        while names.contains(candidate) {
            candidate = "\(base) (\(number))\(suffix)"
            number += 1
        }
        return candidate
    }

    /// 사본 이름(#104): 같은 이름이 없으면 그대로, 있으면 파일 저장처럼 " (1)"·" (2)"…를 붙인다. 예: "윈드밀1 (1).mov".
    func copiedAssetName(for name: String, taken: Set<String>) -> String {
        guard taken.contains(name) else { return name }
        let stem = (name as NSString).deletingPathExtension
        let pathExtension = (name as NSString).pathExtension
        let suffix = pathExtension.isEmpty ? "" : ".\(pathExtension)"
        var number = 1
        while taken.contains("\(stem) (\(number))\(suffix)") {
            number += 1
        }
        return "\(stem) (\(number))\(suffix)"
    }

    /// 원본들의 사본을 `folderID` 폴더(`nil`이면 맨 위)에 만든다(#104, 미디어 패널 복사·붙여넣기). 반환값은 만든 사본 ID(순서대로).
    /// 사본은 같은 파일을 가리키는 항목이다(디스크 파일은 복사하지 않는다). 구간·크롭·색상 레이블·태그도 같고,
    /// 파생 항목처럼 처음 원본의 키를 같이 써 썸네일·파형·프록시를 다시 만들지 않는다. 그래서 사본은 "파생" 표시가 붙고 구간을 다시 정할 수 있다.
    @discardableResult
    mutating func duplicateAssets(_ assetIDs: [MediaAsset.ID], toFolder folderID: MediaFolder.ID?) -> [MediaAsset.ID] {
        let targetFolder = folderID.flatMap { folderID in folders.firstIndex { $0.id == folderID } }
        var taken = Set(assets.map(\.name))
        var copiedIDs: [MediaAsset.ID] = []
        for assetID in assetIDs {
            guard let source = assets.first(where: { $0.id == assetID }) else { continue }
            var copy = MediaAsset(
                id: UUID(), name: copiedAssetName(for: source.name, taken: taken), sourceURL: source.sourceURL, kind: source.kind,
                duration: source.duration, bookmarkData: source.bookmarkData, colorLabel: source.colorLabel, tags: source.tags
            )
            copy.usedRange = source.usedRange
            copy.excludedRanges = source.excludedRanges
            copy.crop = source.crop
            copy.sourceAssetID = source.mediaKey
            taken.insert(copy.name)
            assets.append(copy)
            if let targetFolder {
                folders[targetFolder].assetIDs.append(copy.id)
            }
            copiedIDs.append(copy.id)
        }
        return copiedIDs
    }

    /// 고른 원본들을 각자 있던 폴더(맨 위면 맨 위)에 복제한다(#116, Finder의 ⌘D). 사본 규칙은 `duplicateAssets`와 같다. 사본 ID(순서대로).
    @discardableResult
    mutating func duplicateAssetsInPlace(_ assetIDs: [MediaAsset.ID]) -> [MediaAsset.ID] {
        assetIDs.flatMap { assetID in
            duplicateAssets([assetID], toFolder: folders.first { $0.assetIDs.contains(assetID) }?.id)
        }
    }

    /// 고른 원본·폴더를 담은 새 폴더를 그 자리에 만든다(#110, Finder "선택 항목으로 새로운 폴더 만들기").
    /// 새 폴더는 처음 항목이 있던 곳(폴더면 그 폴더의 부모, 원본이면 그 원본의 폴더, 맨 위면 맨 위)에 생긴다.
    /// 자기 자신 안으로는 옮기지 않는다. 고른 것이 없으면 `nil`.
    @discardableResult
    mutating func addFolder(containing assetIDs: [MediaAsset.ID], folderIDs: [MediaFolder.ID]) -> MediaFolder.ID? {
        let existingFolders = folderIDs.filter { id in folders.contains { $0.id == id } }
        let existingAssets = assetIDs.filter { id in assets.contains { $0.id == id } }
        guard !existingFolders.isEmpty || !existingAssets.isEmpty else { return nil }
        let parentID: MediaFolder.ID? = if let first = existingFolders.first {
            folders.first { $0.id == first }?.parentID
        } else {
            folders.first { $0.assetIDs.contains(existingAssets[0]) }?.id
        }
        let newFolderID = addFolder(named: "", in: parentID)
        for folderID in existingFolders {
            moveFolder(folderID, into: newFolderID)
        }
        moveAssets(existingAssets, toFolder: newFolderID)
        return newFolderID
    }

    /// 같은 파일을 가리키는 파생 항목을 `afterAssetID` 바로 뒤(같은 폴더)에 구간·뺀 구간(#99)·크롭(#85)과 함께 추가한다(#81).
    /// 이름은 `derivedAssetName` 규칙이다(남은 구간들을 감싸는 구간으로 짓는다). 파일을 복사하지 않고, 썸네일·파형·프록시는 처음 원본 것을 같이 쓴다.
    /// 원본이 없거나 이미지거나 남는 구간이 없으면 `nil`.
    mutating func addDerivedAsset(
        from assetID: MediaAsset.ID, usedRange: CMTimeRange, excluded: [CMTimeRange] = [], crop: ClipCrop = ClipCrop(), after afterAssetID: MediaAsset.ID
    ) -> MediaAsset.ID? {
        guard let source = assets.first(where: { $0.id == assetID }), source.isTrimmable,
              let assetIndex = assets.firstIndex(where: { $0.id == afterAssetID })
        else { return nil }
        let clamped = TrimRange.clamped(start: usedRange.start, end: usedRange.end, sourceDuration: source.duration)
        guard let (range, _) = RangeExclusion.hullAndGaps(of: RangeExclusion.kept(bounds: clamped, excluded: excluded)) else { return nil }
        var derived = MediaAsset(
            id: UUID(), name: derivedAssetName(from: source, range: range), sourceURL: source.sourceURL, kind: source.kind,
            duration: source.duration, bookmarkData: source.bookmarkData, colorLabel: source.colorLabel, tags: source.tags
        )
        derived.sourceAssetID = source.mediaKey
        assets.insert(derived, at: assetIndex + 1)
        setUsedRange(clamped, excluded: excluded, crop: crop, for: derived.id)
        if let folderIndex = folders.firstIndex(where: { $0.assetIDs.contains(afterAssetID) }),
           let position = folders[folderIndex].assetIDs.firstIndex(of: afterAssetID)
        {
            folders[folderIndex].assetIDs.insert(derived.id, at: position + 1)
        }
        return derived.id
    }

    /// 원본을 프로젝트에서 뺀다(#60). 폴더에서도 빼고, 그 원본을 쓰는 모든 시퀀스의 클립도 함께 지운다.
    /// 지운 클립 자리는 빈 틈으로 둔다(뒤 클립·자막·마스크와 시간이 어긋나지 않게). 디스크의 파일은 건드리지 않는다.
    mutating func deleteAssets(_ assetIDs: Set<MediaAsset.ID>) {
        assets.removeAll { assetIDs.contains($0.id) }
        for index in folders.indices {
            folders[index].assetIDs.removeAll { assetIDs.contains($0) }
        }
        for index in sequences.indices {
            let clipIDs = sequences[index].tracks.flatMap(\.clips).filter { assetIDs.contains($0.assetID) }.map(\.id)
            sequences[index].removeClips(Set(clipIDs), ripple: false)
        }
    }

    /// 원본을 쓰는 클립 수와 그 클립이 있는 시퀀스 이름(프로젝트 순서). 지우기 전 확인 창에 쓴다.
    func clipUsage(of assetIDs: Set<MediaAsset.ID>) -> (clipCount: Int, sequenceNames: [String]) {
        var clipCount = 0
        var sequenceNames: [String] = []
        for sequence in sequences {
            let count = sequence.tracks.flatMap(\.clips).filter { assetIDs.contains($0.assetID) }.count
            if count > 0 {
                clipCount += count
                sequenceNames.append(sequence.name)
            }
        }
        return (clipCount, sequenceNames)
    }

    /// 시퀀스가 최소 하나는 있어야 하므로 마지막 남은 시퀀스는 지우지 않는다. 원본은 그대로 남는다.
    mutating func deleteSequence(_ sequenceID: EditSequence.ID) {
        guard sequences.count > 1 else { return }
        sequences.removeAll { $0.id == sequenceID }
    }
}

nonisolated extension Project: Identifiable {}
nonisolated extension Project: Equatable {}
