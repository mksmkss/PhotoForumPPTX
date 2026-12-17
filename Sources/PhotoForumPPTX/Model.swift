import AppKit
import ImageIO
import UniformTypeIdentifiers

enum FieldKind: String, CaseIterable, Codable, Identifiable {
    case studentID, name, title, camera, lens, focal, shutter, aperture, iso, note
    var id: String { rawValue }

    var label: String {
        switch self {
        case .studentID: return "学籍番号"
        case .name: return "氏名"
        case .title: return "作品タイトル"
        case .camera: return "カメラ名"
        case .lens: return "レンズ名"
        case .focal: return "焦点距離"
        case .shutter: return "シャッタースピード"
        case .aperture: return "F値"
        case .iso: return "ISO"
        case .note: return "備考(Step Cropなど)"
        }
    }

    /// 文字サイズ(pt)。テンプレートに合わせる
    var fontSize: Double {
        switch self {
        case .studentID, .name: return 10.5
        case .title: return 11
        case .camera, .lens: return 8
        case .focal: return 20
        case .shutter, .aperture, .iso, .note: return 7.5
        }
    }

    /// 同じグループ内は詰め、グループが変わるときだけ間隔を空ける
    var group: Int {
        switch self {
        case .studentID, .name, .title: return 0
        case .camera, .lens: return 1
        case .focal: return 3       // 右カラム中央に大きく
        case .shutter, .aperture, .iso, .note: return 2   // 赤線の下(左寄せ)
        }
    }
}

struct FieldSetting: Codable, Identifiable, Equatable {
    var kind: FieldKind
    var enabled: Bool
    var id: String { kind.rawValue }
}

final class Photo: ObservableObject, Identifiable {
    let id = UUID()
    let url: URL
    let thumbnail: NSImage?
    let pixelSize: CGSize      // 向き補正後
    let orientation: Int

    /// 次の写真と同じスライドに2段組みで並べる
    @Published var pairWithNext = false
    @Published var title = ""
    @Published var camera = ""
    @Published var lens = ""
    @Published var focal = ""
    @Published var shutter = ""
    @Published var aperture = ""
    @Published var iso = ""
    @Published var note = ""
    /// EXIFの生の型番・レンズ名(対応表のキー。表示名の編集で使う)
    var exifCamera = ""
    var exifLens = ""

    init?(url: URL, cameras: MapTable, lenses: MapTable) {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = p[kCGImagePropertyPixelWidth] as? Double,
              let h = p[kCGImagePropertyPixelHeight] as? Double else { return nil }
        self.url = url
        let o = (p[kCGImagePropertyOrientation] as? Int) ?? 1
        orientation = o
        pixelSize = (5...8).contains(o) ? CGSize(width: h, height: w) : CGSize(width: w, height: h)

        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 240,
        ]
        if let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) {
            thumbnail = NSImage(cgImage: cg, size: .zero)
        } else {
            thumbnail = nil
        }

        let exif = p[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        let tiff = p[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]

        if let model = tiff[kCGImagePropertyTIFFModel] as? String {
            exifCamera = model
            camera = Photo.cameraText(model: model, table: cameras)
        }
        if let l = exif[kCGImagePropertyExifLensModel] as? String {
            exifLens = l
            lens = lenses.lookup(l) ?? l
        }
        if let f = exif[kCGImagePropertyExifFocalLength] as? Double {
            // デジタルズーム(RX1R IIIのStep Cropなど)は実効焦点距離に掛ける
            let z = (exif[kCGImagePropertyExifDigitalZoomRatio] as? Double) ?? 1
            focal = String(Int((f * (z > 1 ? z : 1)).rounded()))
            if z > 1.01 { note = "*Step Crop: \(focal)mm equiv." }   // 備考を有効にしたときの初期値
        }
        if let t = exif[kCGImagePropertyExifExposureTime] as? Double { shutter = Photo.shutterText(t) }
        if let a = exif[kCGImagePropertyExifFNumber] as? Double { aperture = Photo.trim(a) }
        if let i = (exif[kCGImagePropertyExifISOSpeedRatings] as? [Int])?.first { iso = String(i) }
    }

    static func cameraText(model: String, table: MapTable) -> String {
        CameraFormat.current.text(model: model, name: table.lookup(model))
    }

    static func trim(_ v: Double) -> String {
        let s = String(format: "%.1f", v)
        return s.hasSuffix(".0") ? String(s.dropLast(2)) : s
    }

    static func shutterText(_ t: Double) -> String {
        if t >= 1 { return trim(t) }
        let f = NumberFormatter()
        f.numberStyle = .decimal
        return "1/" + (f.string(from: NSNumber(value: Int((1 / t).rounded()))) ?? "\(Int((1 / t).rounded()))")
    }
}

@MainActor
final class AppModel: ObservableObject {
    @Published var photos: [Photo] = []
    @Published var fields: [FieldSetting] { didSet { save() } }
    @Published var studentID: String { didSet { save() } }
    @Published var name: String { didSet { save() } }
    @Published var status = ""
    /// スライドに入れるカメラ名の書式(次に読み込む写真から反映)
    @Published var cameraFormat: CameraFormat = .current { didSet { UserDefaults.standard.set(cameraFormat.rawValue, forKey: "cameraFormat") } }
    @Published var update: ReleaseCheck.Found?
    @Published var fonts: SlideFonts { didSet { saveFonts() } }
    /// 撮影情報ボックスの行間(1.0 = 100%)
    @Published var lineSpacing: Double { didSet { UserDefaults.standard.set(lineSpacing, forKey: "lineSpacing") } }
    /// スライドの背景色(RRGGBB)。文字色は明るさから自動で決まる
    @Published var bgHex: String { didSet { UserDefaults.standard.set(bgHex, forKey: "bgHex") } }
    var style: SlideStyle { SlideStyle(bgHex: bgHex) }
    /// 書き出し後にpptxを開く(オフならFinderで表示)
    @Published var openAfterExport: Bool { didSet { UserDefaults.standard.set(openAfterExport, forKey: "openAfterExport") } }
    /// スライドの大きさの倍率(1 = 25.4×14.29cm, 2 = 50.8×28.58cm, 4 = 101.6×57.15cm)。中身も同じ倍率で拡大する
    @Published var slideScale: Int { didSet { UserDefaults.standard.set(slideScale, forKey: "slideScale") } }
    /// 情報欄のデザイン
    @Published var layout: SlideLayout { didSet { UserDefaults.standard.set(layout.rawValue, forKey: "layout") } }
    /// 手入力したレンズ名(マニュアルレンズなど)。一度入れたら候補に出す
    @Published var rememberedLenses: [String] = UserDefaults.standard.stringArray(forKey: "rememberedLenses") ?? []
    /// 手入力したレンズの焦点距離(オールドレンズ用)。レンズ名を選ぶと自動で入る
    @Published var lensFocal: [String: String] = UserDefaults.standard.dictionary(forKey: "lensFocal") as? [String: String] ?? [:]
    /// 赤線と撮影情報(SS・F値など)の間隔の調整(pt。0が標準、+で広がる)
    @Published var lineGap: Double { didSet { UserDefaults.standard.set(lineGap, forKey: "lineGap") } }
    /// カメラ・レンズ / 赤線 / 撮影情報ボックスの幅の調整(pt。0が標準、+で広がる)
    @Published var camWidth: Double { didSet { UserDefaults.standard.set(camWidth, forKey: "camWidth") } }
    @Published var lineWidth: Double { didSet { UserDefaults.standard.set(lineWidth, forKey: "lineWidth") } }
    @Published var lowerWidth: Double { didSet { UserDefaults.standard.set(lowerWidth, forKey: "lowerWidth") } }
    /// 赤線とカメラ・レンズの間隔(pt)と、上下を連動させるか(連動なら「赤線との間隔」の値を上にも使う)
    @Published var upperGap: Double { didSet { UserDefaults.standard.set(upperGap, forKey: "upperGap") } }
    @Published var gapLinked: Bool { didSet { UserDefaults.standard.set(gapLinked, forKey: "gapLinked") } }
    var widths: BoxWidths { BoxWidths(camera: camWidth, line: lineWidth, lower: lowerWidth, upperGap: gapLinked ? lineGap : upperGap) }
    @Published var updating = false
    @Published var pendingNotes: [ReleaseNote] = []

    /// 既存ユーザーか(対応表より先に評価する必要があるので、cameras より前に宣言)。
    /// v1.1以降は初回起動で対応表の版を記録するので、それが残っていれば既存ユーザー
    private let wasExistingUser: Bool = {
        let d = UserDefaults.standard
        return d.object(forKey: "defaultsVersion.cameras.json") != nil || d.object(forKey: "fields") != nil
    }()

    let cameras = MapTable(fileName: "cameras.json", defaults: DefaultTables.cameras, version: DefaultTables.version)
    let lenses = MapTable(fileName: "lenses.json", defaults: DefaultTables.lenses, version: DefaultTables.version)

    init() {
        let d = UserDefaults.standard
        studentID = d.string(forKey: "studentID") ?? ""
        name = d.string(forKey: "name") ?? ""
        fonts = SlideFonts(latin: d.string(forKey: "fontLatin") ?? SlideFonts.default.latin,
                           ea: d.string(forKey: "fontEA") ?? SlideFonts.default.ea)
        lineSpacing = d.object(forKey: "lineSpacing") as? Double ?? 1.0
        bgHex = d.string(forKey: "bgHex") ?? SlideStyle.black.bgHex
        openAfterExport = d.object(forKey: "openAfterExport") as? Bool ?? true
        layout = SlideLayout(rawValue: d.string(forKey: "layout") ?? "") ?? .forum
        slideScale = [1, 2, 4].contains(d.integer(forKey: "slideScale")) ? d.integer(forKey: "slideScale") : 1
        lineGap = d.object(forKey: "lineGap") as? Double ?? 0
        upperGap = d.object(forKey: "upperGap") as? Double ?? 0
        gapLinked = d.object(forKey: "gapLinked") as? Bool ?? true
        camWidth = d.object(forKey: "camWidth") as? Double ?? 0
        lineWidth = d.object(forKey: "lineWidth") as? Double ?? 0
        lowerWidth = d.object(forKey: "lowerWidth") as? Double ?? 0
        let defaultFields: [FieldSetting] = [
            .init(kind: .camera, enabled: true), .init(kind: .lens, enabled: true),
            .init(kind: .focal, enabled: true), .init(kind: .shutter, enabled: true),
            .init(kind: .aperture, enabled: true), .init(kind: .iso, enabled: true),
            .init(kind: .studentID, enabled: false), .init(kind: .name, enabled: false),
            .init(kind: .title, enabled: false), .init(kind: .note, enabled: false),
        ]
        if let data = d.data(forKey: "fields"),
           var saved = try? JSONDecoder().decode([FieldSetting].self, from: data) {
            for f in defaultFields where !saved.contains(where: { $0.kind == f.kind }) { saved.append(f) }
            fields = saved
        } else {
            fields = defaultFields
        }

        // 更新後の初回起動なら「新機能」を出す。新規インストールは出さない。
        // この機能より前の版(v1.3)から更新した人は lastSeen が無いので、設定の有無で既存ユーザーを判定する
        let cur = Links.version
        let last = d.string(forKey: "lastSeenVersion") ?? (wasExistingUser ? "1.3" : cur)
        pendingNotes = ReleaseNotes.between(last, cur)
        d.set(pendingNotes.isEmpty ? cur : last, forKey: "lastSeenVersion")
    }

    func dismissNotes() {
        pendingNotes = []
        UserDefaults.standard.set(Links.version, forKey: "lastSeenVersion")
    }

    private func saveFonts() {
        UserDefaults.standard.set(fonts.latin, forKey: "fontLatin")
        UserDefaults.standard.set(fonts.ea, forKey: "fontEA")
    }

    private func save() {
        let d = UserDefaults.standard
        d.set(studentID, forKey: "studentID")
        d.set(name, forKey: "name")
        if let data = try? JSONEncoder().encode(fields) { d.set(data, forKey: "fields") }
    }

    /// レンズ名を覚える(新しい順・重複なし・最大50件)。対応表にある名前は覚えない
    func rememberLens(_ name: String, focal: String = "") {
        let t = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !lenses.entries.contains(where: { $0.value == t }) else { return }
        let f = focal.trimmingCharacters(in: .whitespaces)
        if !f.isEmpty { lensFocal[t] = f; UserDefaults.standard.set(lensFocal, forKey: "lensFocal") }
        rememberedLenses.removeAll { $0 == t }
        rememberedLenses.insert(t, at: 0)
        if rememberedLenses.count > 50 { rememberedLenses.removeLast() }
        UserDefaults.standard.set(rememberedLenses, forKey: "rememberedLenses")
    }

    // MARK: 取り消し / やり直し(⌘Z / ⇧⌘Z)

    /// スライドの並び・削除用の UndoManager。テキスト欄の取り消し(ウィンドウ側)とは別にしてあり、
    /// ⌘Z は入力中ならテキスト欄へ、そうでなければこちらへ振り分ける(PhotoForumApp の commands)
    let undoManager = UndoManager()

    private typealias Arrangement = [(photo: Photo, pair: Bool)]
    private var arrangement: Arrangement { photos.map { ($0, $0.pairWithNext) } }

    private func restore(_ a: Arrangement, name: String) {
        let current = arrangement
        undoManager.registerUndo(withTarget: self) { target in
            MainActor.assumeIsolated { target.restore(current, name: name) }
        }
        undoManager.setActionName(name)
        photos = a.map(\.photo)
        for (p, pair) in a { p.pairWithNext = pair }
    }

    /// 並び・削除・追加の変更を、取り消せる形で行う
    private func undoable(_ name: String, _ body: () -> Void) {
        let before = arrangement
        body()
        undoManager.registerUndo(withTarget: self) { target in
            MainActor.assumeIsolated { target.restore(before, name: name) }
        }
        undoManager.setActionName(name)
    }

    func remove(_ id: UUID) { undoable("写真を削除") { _ = detach(id) } }

    /// スライド単位の並び(2段組みは2枚で1スライド)
    var slides: [[Photo]] { PPTXBuilder.slideGroups(photos) }

    /// 右側の相方になっている写真の pairWithNext を落とし、左右の組が崩れないようにする
    private func normalizePairs() {
        var i = 0
        while i < photos.count {
            if photos[i].pairWithNext, i + 1 < photos.count { photos[i + 1].pairWithNext = false; i += 2 }
            else { photos[i].pairWithNext = false; i += 1 }
        }
    }

    /// 写真を取り出す(組の片方なら、残った方は単独スライドに戻る)
    private func detach(_ id: UUID) -> Photo? {
        guard let i = photos.firstIndex(where: { $0.id == id }) else { return nil }
        let p = photos.remove(at: i)
        if i > 0, photos[i - 1].pairWithNext, p.pairWithNext == false { photos[i - 1].pairWithNext = false }
        p.pairWithNext = false
        normalizePairs()
        return p
    }

    /// ドラッグした写真を、target と同じスライドの右側に並べる(target が単独スライドのときだけ)
    func place(_ id: UUID, besides target: UUID) {
        guard id != target, photos.contains(where: { $0.id == id }) else { return }
        undoable("写真を移動") {
            guard let p = detach(id), let t = photos.firstIndex(where: { $0.id == target }) else { return }
            photos.insert(p, at: t + 1)
            photos[t].pairWithNext = true
            normalizePairs()
        }
    }

    /// スライドごと(2段組みなら2枚とも)、slideIndex 番目のスライドの手前に移動する
    func moveSlide(_ id: UUID, beforeSlide slideIndex: Int) {
        let groups = slides
        guard let from = groups.firstIndex(where: { $0.contains { $0.id == id } }) else { return }
        // 自分の直前・直後の隙間への移動は何も変わらない
        guard slideIndex != from, slideIndex != from + 1 else { return }
        undoable("スライドを移動") {
            var order = groups
            let g = order.remove(at: from)
            order.insert(g, at: slideIndex > from ? slideIndex - 1 : slideIndex)
            photos = order.flatMap { $0 }
            for grp in order where grp.count == 2 { grp[0].pairWithNext = true; grp[1].pairWithNext = false }
            for grp in order where grp.count == 1 { grp[0].pairWithNext = false }
        }
    }

    /// ドラッグした写真を、slideIndex 番目のスライドの手前(末尾なら最後)に単独スライドとして置く
    func place(_ id: UUID, beforeSlide slideIndex: Int) {
        guard photos.contains(where: { $0.id == id }) else { return }
        undoable("写真を移動") {
            guard let p = detach(id) else { return }
            let groups = slides
            let at = groups.prefix(max(0, slideIndex)).reduce(0) { $0 + $1.count }
            photos.insert(p, at: min(at, photos.count))
            normalizePairs()
        }
    }

    func add(urls: [URL]) {
        undoable("写真を追加") {
            for u in urls {
                if let p = Photo(url: u, cameras: cameras, lenses: lenses) { photos.append(p) }
            }
        }
    }

    func openPanel() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.image]
        if panel.runModal() == .OK { add(urls: panel.urls) }
    }

    func export() {
        guard !photos.isEmpty else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "pptx")!]
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        panel.nameFieldStringValue = "写真投稿フォーラム_\(f.string(from: Date())).pptx"
        panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        guard panel.runModal() == .OK, let out = panel.url else { return }
        do {
            let template = Bundle.main.url(forResource: "template", withExtension: "pptx")
                ?? URL(fileURLWithPath: FileManager.default.currentDirectoryPath + "/Resources/template.pptx")
            try PPTXBuilder.build(template: template, output: out, photos: photos, fields: fields,
                                  studentID: studentID, name: name, fonts: fonts, lineSpacing: lineSpacing, style: style, layout: layout, lineGap: lineGap, scale: slideScale, widths: widths)
            photos.forEach { rememberLens($0.lens, focal: $0.focal) }
            status = "書き出しました: \(out.lastPathComponent)"
            if openAfterExport { NSWorkspace.shared.open(out) } else { NSWorkspace.shared.activateFileViewerSelecting([out]) }
        } catch {
            status = "失敗: \(error.localizedDescription)"
        }
    }

    /// 最新版の確認。manual=true のときは「最新です」「失敗」も表示する
    func checkForUpdate(manual: Bool = false) async {
        do {
            if let f = try await ReleaseCheck.newer(than: Updater.currentVersion) {
                update = f
            } else if manual {
                status = "最新版です (v\(Updater.currentVersion))"
            }
        } catch {
            if manual { status = "更新の確認に失敗しました: \(error.localizedDescription)" }
        }
    }

    /// ボタンひとつ: ダウンロード → 入れ替え → 再起動
    func installUpdate() async {
        guard let f = update, !updating else { return }
        updating = true
        defer { updating = false }
        do {
            let zip = try await ReleaseCheck.download(f.zipURL)
            Updater.install(zip: zip, confirm: false)
        } catch {
            status = "ダウンロードに失敗しました: \(error.localizedDescription)"
        }
    }
}
