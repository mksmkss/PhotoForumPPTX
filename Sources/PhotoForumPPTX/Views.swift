import SwiftUI

@main
struct PhotoForumApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            ContentView().environmentObject(model).frame(minWidth: 820, minHeight: 560)
        }
        .commands {
            CommandGroup(after: .appInfo) {
                Button("アップデートを確認…") { Task { await model.checkForUpdate(manual: true) } }
                Button("zipファイルからアップデート…") { Updater.chooseZip() }
            }
            CommandGroup(replacing: .undoRedo) {
                Button("取り消す") { Self.undo(model, redo: false) }
                    .keyboardShortcut("z", modifiers: .command)
                Button("やり直す") { Self.undo(model, redo: true) }
                    .keyboardShortcut("z", modifiers: [.command, .shift])
            }
            HelpCommands()
        }
        Window("使い方", id: "help") { HelpView() }
        Window("新機能", id: "whatsnew") { WhatsNewWindow() }
        Settings {
            SettingsView().environmentObject(model)
        }
    }
}

extension PhotoForumApp {
    /// テキスト入力中は入力欄の取り消し、それ以外はスライドの取り消し
    @MainActor static func undo(_ model: AppModel, redo: Bool) {
        if let tv = NSApp.keyWindow?.firstResponder as? NSTextView, tv.isFieldEditor || tv.isEditable {
            if redo { tv.undoManager?.redo() } else { tv.undoManager?.undo() }
        } else if redo { model.undoManager.redo() } else { model.undoManager.undo() }
    }
}

struct ContentView: View {
    @EnvironmentObject var model: AppModel
    @State private var targeted = false
    @State private var gapTarget: Int?
    @State private var slotTarget: UUID?

    var body: some View {
        VStack(spacing: 0) {
            if let u = model.update { updateBanner(u) }
            HStack(spacing: 0) {
                photoList
                Divider()
                sidebar.frame(width: 260)
            }
        }
        .task { await model.checkForUpdate() }
        .sheet(isPresented: Binding(get: { !model.pendingNotes.isEmpty }, set: { if !$0 { model.dismissNotes() } })) {
            WhatsNewView(notes: model.pendingNotes) { model.dismissNotes() }
        }
        .overlay(alignment: .bottom) {
            if !model.status.isEmpty {
                Text(model.status).padding(8).background(.regularMaterial, in: Capsule()).padding(.bottom, 8)
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $targeted) { providers in
            for p in providers {
                _ = p.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    Task { @MainActor in
                        // zip をドロップしたらアップデートとして扱う
                        if url.pathExtension.lowercased() == "zip" { Updater.install(zip: url) } else { model.add(urls: [url]) }
                    }
                }
            }
            return true
        }
        .overlay { if targeted { RoundedRectangle(cornerRadius: 8).stroke(Color.accentColor, lineWidth: 3).padding(4) } }
    }

    func updateBanner(_ u: ReleaseCheck.Found) -> some View {
        HStack {
            Image(systemName: "arrow.down.circle.fill")
            Text("新しい版 v\(u.version) があります(現在 v\(Updater.currentVersion))")
            Spacer()
            if model.updating { ProgressView().controlSize(.small); Text("更新中…") }
            else {
                Button("あとで") { model.update = nil }
                Button("今すぐ更新") { Task { await model.installUpdate() } }.buttonStyle(.borderedProminent)
            }
        }
        .padding(8).background(Color.accentColor.opacity(0.18))
    }

    var photoList: some View {
        VStack(spacing: 0) {
            HStack {
                Button("写真を選択…") { model.openPanel() }
                Text("(ドラッグ&ドロップも可 / 新しいzipを落とすとアップデート)").foregroundStyle(.secondary).font(.caption)
                Spacer()
                Button("書き出し (.pptx)") { model.export() }
                    .buttonStyle(.borderedProminent).disabled(model.photos.isEmpty)
            }.padding(10)
            Divider()
            if model.photos.isEmpty {
                Text("写真を選ぶと、EXIFを読み取って1枚1ページで並べます(写真をドラッグして2枚並べも可)").foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    let slides = model.slides
                    LazyVStack(spacing: 0) {
                        ForEach(Array(slides.enumerated()), id: \.offset) { i, group in
                            gap(before: i)
                            slideCard(group, number: i + 1)
                        }
                        gap(before: slides.count)
                    }
                    .padding(.horizontal, 10)
                    .background(DragAutoScroll())
                }
            }
        }
    }

    /// スライドごとドラッグするときの目印(写真単体のドラッグは UUID だけ)
    static let slidePrefix = "slide:"

    /// スライドの間。ここにドロップすると、その位置に単独スライドとして入る
    func gap(before index: Int) -> some View {
        Color.clear.frame(height: 14)
            .overlay(Capsule().fill(Color.accentColor).frame(height: 3).opacity(gapTarget == index ? 1 : 0))
            .contentShape(Rectangle())
            .dropDestination(for: String.self) { items, _ in
                guard let s = items.first else { return false }
                if s.hasPrefix(Self.slidePrefix) {
                    guard let id = UUID(uuidString: String(s.dropFirst(Self.slidePrefix.count))) else { return false }
                    model.moveSlide(id, beforeSlide: index); return true
                }
                guard let id = UUID(uuidString: s) else { return false }
                model.place(id, beforeSlide: index); return true
            } isTargeted: { gapTarget = $0 ? index : (gapTarget == index ? nil : gapTarget) }
    }

    /// 1スライド分。写真が1枚なら右に「並べる」ためのドロップ枠を出す
    func slideCard(_ group: [Photo], number: Int) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Image(systemName: "line.3.horizontal")
                Text("スライド \(number)")
                Spacer()
            }
            .font(.caption).foregroundStyle(.secondary)
            .contentShape(Rectangle())
            HStack(alignment: .top, spacing: 10) {
                ForEach(group) { p in
                    PhotoRow(photo: p, compact: group.count == 2, onRemove: { model.remove(p.id) })
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                }
                if group.count == 1, let only = group.first {
                    pairSlot(for: only)
                }
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.08)))
        // カードの余白・見出しをつかんでスライドごと移動(入力欄・サムネイルは各自の操作が優先)
        .contentShape(Rectangle())
        .draggable(Self.slidePrefix + (group.first?.id.uuidString ?? "")) {
            DragAutoScroll.began()
            return Text("スライド \(number)").padding(8).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
        }
    }

    func pairSlot(for target: Photo) -> some View {
        RoundedRectangle(cornerRadius: 6)
            .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [5]))
            .foregroundStyle(slotTarget == target.id ? Color.accentColor : Color.secondary.opacity(0.5))
            .frame(width: 96, height: 80)
            .overlay(Text("写真をここに\nドラッグして\n左右に並べる").font(.caption2).multilineTextAlignment(.center).foregroundStyle(.secondary))
            .dropDestination(for: String.self) { items, _ in
                guard let id = items.first.flatMap(UUID.init(uuidString:)) else { return false }
                model.place(id, besides: target.id); return true
            } isTargeted: { slotTarget = $0 ? target.id : (slotTarget == target.id ? nil : slotTarget) }
    }

    var sidebar: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("スライドに入れる項目").font(.headline)
            Text("学籍番号・氏名・タイトルは上から順に配置。カメラ・レンズ・露出情報は下部(赤線の上下)、焦点距離は右カラム中央に固定です。")
                .font(.caption).foregroundStyle(.secondary)
            List {
                ForEach($model.fields) { $f in
                    Toggle(f.kind.label, isOn: $f.enabled)
                }
                .onMove { model.fields.move(fromOffsets: $0, toOffset: $1) }
            }
            .frame(minHeight: 260)
            if model.fields.first(where: { $0.kind == .studentID })?.enabled == true {
                TextField("学籍番号", text: $model.studentID)
            }
            if model.fields.first(where: { $0.kind == .name })?.enabled == true {
                TextField("氏名", text: $model.name)
            }
            Spacer()
        }.padding(10)
    }
}

struct PhotoRow: View {
    @ObservedObject var photo: Photo
    @EnvironmentObject var model: AppModel
    /// 2段組みのとき。幅が半分になるので縦に並べる
    var compact = false
    var onRemove: () -> Void

    var body: some View {
        let layout = compact ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
        layout {
            Group {
                if let t = photo.thumbnail { Image(nsImage: t).resizable().scaledToFit() } else { Color.gray }
            }
            .frame(width: compact ? nil : 110, height: 80).frame(maxWidth: compact ? .infinity : nil).background(Color.black)
            .draggable(photo.id.uuidString) {
                let _ = DragAutoScroll.began()
                if let t = photo.thumbnail { Image(nsImage: t).resizable().scaledToFit().frame(width: 90, height: 66) }
            }
            .help("ドラッグして並べ替え・2段組み")
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(photo.url.lastPathComponent).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    Spacer()
                    Button(role: .destructive, action: onRemove) { Image(systemName: "xmark.circle") }.buttonStyle(.borderless)
                }
                if model.fields.first(where: { $0.kind == .title })?.enabled == true {
                    TextField("作品タイトル", text: $photo.title)
                }
                if model.fields.first(where: { $0.kind == .note })?.enabled == true {
                    TextField("備考 (例: *Step Crop: 70mm equiv.)", text: $photo.note)
                }
                if compact {
                    HStack(spacing: 2) { suggestField("カメラ", $photo.camera, cameraCandidates); NameEditButton(photo: photo, lens: false) }
                    HStack(spacing: 2) { SuggestField(label: "レンズ", text: $photo.lens, candidates: lensCandidates, allowsBreak: true, onCommit: { model.rememberLens($0, focal: photo.focal) }); NameEditButton(photo: photo, lens: true) }
                    HStack { field("焦点距離(mm)", $photo.focal); field("SS", $photo.shutter) }
                    HStack { field("F", $photo.aperture); field("ISO", $photo.iso) }
                } else {
                    Grid(alignment: .leading, horizontalSpacing: 6, verticalSpacing: 3) {
                        GridRow {
                            HStack(spacing: 2) { suggestField("カメラ", $photo.camera, cameraCandidates); NameEditButton(photo: photo, lens: false) }
                            HStack(spacing: 2) { SuggestField(label: "レンズ", text: $photo.lens, candidates: lensCandidates, allowsBreak: true, onCommit: { model.rememberLens($0, focal: photo.focal) }); NameEditButton(photo: photo, lens: true) }
                        }
                        GridRow {
                            HStack { field("焦点距離(mm)", $photo.focal); field("SS", $photo.shutter) }
                            HStack { field("F", $photo.aperture); field("ISO", $photo.iso) }
                        }
                    }
                }
            }
        }.padding(.vertical, 4)
        // 同じ機種・同じレンズの他の写真にも、表示名の変更をそろえる
        .onChange(of: photo.camera) { c in
            guard !photo.exifCamera.isEmpty else { return }
            for p in model.photos where p !== photo && p.exifCamera == photo.exifCamera && p.camera != c { p.camera = c }
        }
        .onChange(of: photo.lens) { l in
            guard !photo.exifLens.isEmpty else { return }
            for p in model.photos where p !== photo && p.exifLens == photo.exifLens && p.lens != l { p.lens = l }
        }
        // 覚えているレンズを選んだら、焦点距離が空のときだけ自動で入れる
        .onChange(of: photo.lens) { l in
            if photo.focal.isEmpty, let f = model.lensFocal[l.trimmingCharacters(in: .whitespacesAndNewlines)] { photo.focal = f }
        }
    }

    /// 対応表の表示名(カメラは「表示名 / 型番」)
    var cameraCandidates: [String] {
        model.cameras.entries.filter { !$0.key.isEmpty }.map { e in
            e.value.isEmpty || e.value == e.key ? e.key : "\(e.value) / \(e.key)"
        }
    }

    /// 対応表の表示名 + 今読み込んでいる写真のEXIFレンズ名(重複除く)
    var lensCandidates: [String] {
        var out: [String] = []
        for c in model.lenses.entries.map(\.value) + model.rememberedLenses + model.photos.map(\.lens) where !c.isEmpty && !out.contains(c) { out.append(c) }
        return out
    }

    func suggestField(_ label: String, _ b: Binding<String>, _ candidates: [String]) -> some View {
        SuggestField(label: label, text: b, candidates: candidates, allowsBreak: true)
    }

    func field(_ label: String, _ b: Binding<String>) -> some View {
        TextField(label, text: b).textFieldStyle(.roundedBorder).font(.caption)
    }
}

struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        TabView {
            GeneralSettings().tabItem { Label("一般", systemImage: "gearshape") }
            CameraSettings()
                .tabItem { Label("カメラ名", systemImage: "camera") }
            CameraSettings(lens: true)
                .tabItem { Label("レンズ名", systemImage: "camera.aperture") }
            FontSettings().tabItem { Label("フォント", systemImage: "textformat") }
            LayoutSettings().tabItem { Label("レイアウト", systemImage: "rectangle.split.2x1") }
            BackgroundSettings().tabItem { Label("背景", systemImage: "paintpalette") }
            SpacingSettings().tabItem { Label("行間", systemImage: "text.alignleft") }
            AboutSettings().tabItem { Label("情報", systemImage: "info.circle") }
        }
        .frame(width: 620, height: 520).padding()
    }
}

/// カメラ名・レンズ名の対応表。行ごとに表示名の改行位置を決められ、選んだ行がスライドのプレビューに出る
struct CameraSettings: View {
    var lens = false
    @EnvironmentObject var model: AppModel
    @State private var image: NSImage?
    /// プレビューに使う行(表示名の欄をクリックした行)
    @State private var selectedID: UUID?

    /// クリックした行。まだなければ、表示名に空白を含む最初の行(なければ先頭の行)
    private func sample(_ table: MapTable) -> MapEntry {
        table.entries.first { $0.id == selectedID }
            ?? table.entries.first { !$0.key.isEmpty && ($0.value.contains(" ") || $0.value.contains("\n")) }
            ?? table.entries.first
            ?? MapEntry(key: "ILCE-1M2", value: "α1 II")
    }

    private func cameraText(_ e: MapEntry) -> String { model.cameraFormat.text(model: e.key.trimmingCharacters(in: .whitespaces), name: e.value) }
    private func lensText(_ e: MapEntry) -> String { e.value.isEmpty ? e.key : e.value }
    private func shown(_ s: String) -> String { s.replacingOccurrences(of: "\n", with: " ⏎ ") }

    /// 選んだ行の表示名の、改行位置の候補(単語の切れ目)。選ぶとその位置で改行が入る
    @ViewBuilder private func breakPicker(_ table: MapTable) -> some View {
        if let i = table.entries.firstIndex(where: { $0.id == sample(table).id }) {
            let e = table.entries[i]
            let base = (e.value.isEmpty && lens ? e.key : e.value).replacingOccurrences(of: "\n", with: " ")
            let words = base.split(separator: " ").map(String.init)
            if words.count >= 2 {
                let current = e.value.firstIndex(of: "\n").map { e.value[..<$0].split(separator: " ").count } ?? 0
                VStack(alignment: .leading, spacing: 2) {
                    Text("改行する位置").font(.caption).foregroundStyle(.secondary)
                    Picker("", selection: Binding(get: { current }, set: { k in
                        selectedID = e.id
                        table.entries[i].value = k == 0 ? words.joined(separator: " ")
                            : words[..<k].joined(separator: " ") + "\n" + words[k...].joined(separator: " ")
                    })) {
                        Text(lens ? "なし" : "自動(長いときだけ2行)").tag(0)
                        ForEach(1..<words.count, id: \.self) { k in
                            Text(words[..<k].joined(separator: " ") + " ⏎ " + words[k...].joined(separator: " ")).tag(k)
                        }
                    }.pickerStyle(.radioGroup).labelsHidden()
                }
            }
        }
    }

    var body: some View {
        let table = lens ? model.lenses : model.cameras
        let sampleEntry = sample(table)
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    if lens {
                        Text("プレビューは、表示名の欄をクリックした行です。コンパクトでは1行目が左寄せ・2行目が右寄せ、フォーラム標準では1行に並べます")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        breakPicker(table)
                    } else {
                        Text("スライドに入れる書式").font(.caption).foregroundStyle(.secondary)
                        Picker("", selection: $model.cameraFormat) {
                            ForEach(CameraFormat.allCases) { Text($0.label).tag($0) }
                        }.pickerStyle(.radioGroup).labelsHidden()
                        Text("プレビューは、表示名の欄をクリックした行です(2行になるのは「コンパクト」のときだけ)")
                            .font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        breakPicker(table)
                    }
                }
                ZStack {
                    Color.secondary.opacity(0.12)
                    if let image { Image(nsImage: image).resizable().scaledToFit() } else { ProgressView() }
                }
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                .frame(maxWidth: 300)
                .overlay(Rectangle().stroke(Color.secondary.opacity(0.4)))
            }
            .padding([.horizontal, .top])
            .task(id: "\(lens)\(sampleEntry.id)\(sampleEntry.key)\(sampleEntry.value)\(model.cameraFormat)\(model.layout)\(model.bgHex)\(model.fonts.latin)\(model.fonts.ea)\(model.lineSpacing)\(model.lineGap)\(model.widths)") {
                // 対応表の編集中の値を反映するため、いまの表から同じ行を引き直す
                let e = sampleEntry
                image = lens
                    ? await LayoutPreview.render(model: model, layout: model.layout, twoUp: false, lens: lensText(e))
                    : await LayoutPreview.render(model: model, layout: model.layout, twoUp: false, camera: cameraText(e))
            }
            TableEditor(title: lens ? "EXIFのレンズ名 → 表示名(未登録ならEXIFの名前をそのまま使います。右端が、スライドに実際に入る文字です)"
                                    : "EXIFのカメラ型番 → 表示名(右端が、スライドに実際に入る文字です)",
                        keyLabel: lens ? "EXIFのレンズ名" : "EXIFの型番", valueLabel: "表示名", table: table,
                        result: { shown(lens ? lensText($0) : cameraText($0)) },
                        onSelect: { selectedID = $0.id })
        }
    }
}

struct TableEditor: View {
    let title: String, keyLabel: String, valueLabel: String
    @ObservedObject var table: MapTable
    /// 各行の「スライドに入る文字」。nilなら出さない
    var result: ((MapEntry) -> String)?
    /// 表示名の欄をクリックした行
    var onSelect: ((MapEntry) -> Void)?

    var body: some View {
        VStack(alignment: .leading) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            List {
                ForEach($table.entries) { $e in
                    HStack {
                        TextField(keyLabel, text: $e.key)
                        Image(systemName: "arrow.right").foregroundStyle(.secondary)
                        BreakableTextField(placeholder: valueLabel,
                                           text: Binding(get: { e.value }, set: { e.value = $0; onSelect?(e) }),
                                           editing: Binding(get: { false }, set: { if $0 { onSelect?(e) } }))
                        if let result, !(e.key.isEmpty && e.value.isEmpty) {
                            Text("→ " + result(e)).font(.caption).foregroundStyle(.secondary)
                                .lineLimit(1).frame(width: 170, alignment: .leading)
                        }
                        Button {
                            table.entries.removeAll { $0.id == e.id }
                        } label: { Image(systemName: "minus.circle.fill").foregroundStyle(.red) }
                            .buttonStyle(.borderless)
                    }
                    .contentShape(Rectangle())
                    .simultaneousGesture(TapGesture().onEnded { onSelect?(e) })
                }
                .onDelete { table.entries.remove(atOffsets: $0) }
            }
            HStack {
                Button("追加") { table.entries.insert(MapEntry(key: "", value: ""), at: 0) }
                Button("初期値に戻す") { table.reset() }
                Spacer()
                Text("変更は次に読み込む写真から反映されます").font(.caption).foregroundStyle(.secondary)
            }
        }.padding()
    }
}

/// 入力欄 + 横の候補メニュー + 入力中に下へ出る候補リスト(入力文字で絞り込み)
struct SuggestField: View {
    let label: String
    @Binding var text: String
    let candidates: [String]
    /// レンズ名など、改行(2段表示)を入れられる欄
    var allowsBreak = false
    /// 入力が終わった(フォーカスが外れた)とき
    var onCommit: (String) -> Void = { _ in }
    @FocusState private var focused: Bool
    @State private var editing = false
    @State private var open = false

    private var matches: [String] {
        let q = text.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return [] }
        return candidates.filter { $0.lowercased().contains(q) && $0 != text }
    }

    var body: some View {
        HStack(spacing: 2) {
            if allowsBreak {
                // Return でカーソル位置に改行を入れられる欄(SwiftUIのTextFieldでは不可)
                BreakableTextField(placeholder: label, text: $text, editing: $editing)
            } else {
                TextField(label, text: $text)
                    .textFieldStyle(.roundedBorder).font(.caption)
                    .focused($focused)
                    .onChange(of: focused) { editing = $0 }
            }
            Menu {
                if candidates.isEmpty { Text("候補なし") }
                ForEach(candidates, id: \.self) { c in Button(c) { text = c } }
            } label: { Image(systemName: "chevron.down.circle") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            if allowsBreak {
                Button { text = text.contains("\n") ? text.replacingOccurrences(of: "\n", with: " ") : text + "\n" } label: { Image(systemName: "return") }
                    .buttonStyle(.borderless).help("2段にする(1行目は左寄せ・2行目は右寄せ)/ 解除")
            }
        }
        // 候補はポップオーバーで欄の下に出す(レイアウトに影響せず、Listの行にも切られない)
        .popover(isPresented: Binding(get: { open && !matches.isEmpty }, set: { open = $0 }),
                 attachmentAnchor: .rect(.bounds), arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(matches.prefix(6), id: \.self) { c in
                    Button { text = c; open = false } label: {
                        Text(c).font(.caption).frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 8).padding(.vertical, 4).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
            .frame(minWidth: 220).padding(4)
        }
        .onChange(of: editing) { f in
            if f { open = true } else {
                onCommit(text)
                // クリックで候補を選べるよう、フォーカスが外れてから少し待って閉じる
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { if !editing { open = false } }
            }
        }
        .onChange(of: text) { _ in if editing { open = true } }
    }
}

/// 複数行(折り返しあり)の1行風テキスト欄。Return でカーソル位置に改行を入れ、フォーカスの出入りを通知する
struct BreakableTextField: NSViewRepresentable {
    let placeholder: String
    @Binding var text: String
    @Binding var editing: Bool

    func makeNSView(context: Context) -> NSTextField {
        let f = NSTextField()
        f.placeholderString = placeholder
        f.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        f.bezelStyle = .roundedBezel
        f.usesSingleLineMode = false
        f.cell?.wraps = true
        f.cell?.isScrollable = false
        f.lineBreakMode = .byWordWrapping
        f.delegate = context.coordinator
        f.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return f
    }

    func updateNSView(_ f: NSTextField, context: Context) {
        context.coordinator.parent = self
        if f.stringValue != text { f.stringValue = text }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView f: NSTextField, context: Context) -> CGSize? {
        let w = proposal.width ?? 200
        let h = f.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: w, height: .greatestFiniteMagnitude)).height ?? 22
        return CGSize(width: w, height: max(h, 22))
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: BreakableTextField
        var isEditing = false
        init(_ p: BreakableTextField) { parent = p }

        func controlTextDidBeginEditing(_ n: Notification) { isEditing = true; parent.editing = true }
        func controlTextDidEndEditing(_ n: Notification) { isEditing = false; parent.editing = false }
        func controlTextDidChange(_ n: Notification) {
            if let f = n.object as? NSTextField { parent.text = f.stringValue }
        }
        func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
            if sel == #selector(NSResponder.insertNewline(_:)) {
                textView.insertNewlineIgnoringFieldEditor(nil)
                return true
            }
            return false
        }
    }
}

/// スライドに使うフォントの初期値(欧文・和文)
struct FontSettings: View {
    @EnvironmentObject var model: AppModel
    private let families = NSFontManager.shared.availableFontFamilies.sorted()

    /// 一覧にない名前(テンプレート既定のMS Pゴシックなど)も選択肢に残す
    private func options(_ current: String) -> [String] {
        families.contains(current) ? families : [current] + families
    }

    var body: some View {
        Form {
            Picker("欧文フォント", selection: $model.fonts.latin) {
                ForEach(options(model.fonts.latin), id: \.self) { Text($0).tag($0) }
            }
            Picker("和文フォント", selection: $model.fonts.ea) {
                ForEach(options(model.fonts.ea), id: \.self) { Text($0).tag($0) }
            }
            Text("Shutter Speed: 1/800 sec   α1 II / ILCE-1M2   「作品タイトル」")
                .font(.custom(model.fonts.latin, size: 14)).padding(.vertical, 6)
            HStack {
                Button("初期値(Arial)に戻す") { model.fonts = .default }
                Spacer()
            }
            Text("pptxを開く環境に、選んだフォントが入っていないと別のフォントで表示されます。配布や提出には、Calibri や游ゴシックなど標準的なものがおすすめです。")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding()
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

/// スライドの背景色。文字色は背景の明るさから自動で白/黒になる
struct BackgroundSettings: View {
    @EnvironmentObject var model: AppModel

    private var color: Binding<Color> {
        Binding(
            get: { Color(hex: model.bgHex) },
            set: { model.bgHex = $0.hex }
        )
    }

    var body: some View {
        Form {
            HStack {
                Button("黒") { model.bgHex = SlideStyle.black.bgHex }
                Button("ライトグレー") { model.bgHex = SlideStyle.lightGray.bgHex }
                ColorPicker("カスタム", selection: color, supportsOpacity: false)
                Spacer()
                Text("#\(model.bgHex)").monospaced().foregroundStyle(.secondary)
            }
            // プレビュー(実際のスライドの文字色)
            VStack(spacing: 4) {
                Text("5226C019").font(.system(size: 17))
                Text("α1 II / ILCE-1M2").font(.system(size: 13))
                Text("Shutter Speed: 1/800 sec").font(.system(size: 12))
            }
            .foregroundStyle(Color(hex: model.style.textHex))
            .frame(maxWidth: .infinity, minHeight: 130)
            .background(Color(hex: model.bgHex))
            .overlay(Rectangle().stroke(Color.secondary.opacity(0.4)))
            Text("カラーパネルの「スライダー」タブでRGB・CMYKの数値を指定でき、「カラーパレット」などから選ぶこともできます。文字色は背景が明るいと黒、暗いと白に自動で切り替わります。")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding()
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

struct GeneralSettings: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        Form {
            Toggle("書き出したらpptxを自動で開く", isOn: $model.openAfterExport)
            Text("オフにすると、書き出したファイルをFinderで表示します。")
                .font(.caption).foregroundStyle(.secondary)
            Picker("スライドのサイズ", selection: $model.slideScale) {
                Text("25.4 × 14.29 cm(標準)").tag(1)
                Text("50.8 × 28.58 cm").tag(2)
                Text("101.6 × 57.15 cm").tag(4)
            }
            Text("文字・写真・線は、スライドの大きさに合わせて同じ比率で拡大されます。")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding()
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

extension Color {
    init(hex: String) {
        let v = Int(hex, radix: 16) ?? 0
        self.init(.sRGB, red: Double((v >> 16) & 255) / 255, green: Double((v >> 8) & 255) / 255, blue: Double(v & 255) / 255)
    }
    /// sRGBに変換したRRGGBB
    var hex: String {
        let c = NSColor(self).usingColorSpace(.sRGB) ?? .black
        return String(format: "%02X%02X%02X", Int((c.redComponent * 255).rounded()), Int((c.greenComponent * 255).rounded()), Int((c.blueComponent * 255).rounded()))
    }
}

/// 撮影情報ボックス(Shutter Speed / Aperture / ISO)の行間と、赤線との間隔。デモテキストで見ながら調整する
struct SpacingSettings: View {
    @EnvironmentObject var model: AppModel
    private let demo = ["Shutter Speed: 1/1,000 sec", "Aperture: f/5.6", "ISO: 400", "Step Crop"]
    private let scale = 1.6          // スライド上の7.5ptを画面で見やすく拡大

    /// ダブルクリックで初期値に戻るスライダー
    private func resettable(_ s: Slider<EmptyView, EmptyView>, _ value: Binding<Double>, _ initial: Double) -> some View {
        s.modifier(DoubleClickReset(value: value, initial: initial))
    }

    private func gapRow(_ label: String, _ value: Binding<Double>) -> some View {
        HStack {
            Text(label).frame(width: 110, alignment: .leading)
            resettable(Slider(value: value, in: -4...12, step: 0.5), value, 0)
            Text(String(format: "%+.1fpt", value.wrappedValue)).monospacedDigit().frame(width: 48, alignment: .trailing)
        }
    }

    private func widthRow(_ label: String, _ value: Binding<Double>) -> some View {
        HStack {
            Text(label).frame(width: 80, alignment: .leading)
            resettable(Slider(value: value, in: -20...40, step: 1), value, 0)
            Text(String(format: "%+.0fpt", value.wrappedValue)).monospacedDigit().frame(width: 48, alignment: .trailing)
        }
    }

    var body: some View {
        Form {
            HStack {
                Text("行間").frame(width: 80, alignment: .leading)
                resettable(Slider(value: $model.lineSpacing, in: 0.8...2.0, step: 0.05), $model.lineSpacing, 1.0)
                Text("\(Int((model.lineSpacing * 100).rounded()))%").monospacedDigit().frame(width: 48, alignment: .trailing)
            }
            Toggle("赤線との間隔を上下で連動させる", isOn: $model.gapLinked)
            if model.gapLinked {
                gapRow("赤線との間隔", $model.lineGap)
            } else {
                gapRow("上(カメラ・レンズ)", $model.upperGap)
                gapRow("下(撮影情報)", $model.lineGap)
            }
            Divider()
            widthRow("赤線の長さ", $model.lineWidth)
            widthRow("カメラ・レンズ", $model.camWidth)
            widthRow("撮影情報", $model.lowerWidth)
            // スライドの情報欄と同じ構成(カメラ・レンズ → 赤線 → 撮影情報)。点線は各テキストボックスの範囲
            VStack(spacing: 0) {
                let layout = model.layout
                var panel = Panel.single(layout).adjusted(model.widths)     // 実際のスライドと同じ寸法
                // コンパクトでは、撮影情報の文字が標準の赤線より広ければ、赤線・カメラ・撮影情報の幅がそろって広がる(スライドと同じ)
                let demoW = Int(demo.map { PPTXBuilder.textWidthPt($0, size: layout.fontSize(.shutter), font: model.fonts.latin) }.max()! * 12700)
                let _ = { if layout == .compact, demoW > panel.lineW - panel.lineAdj { panel.baseExtra = demoW - (panel.lineW - panel.lineAdj) } }()
                // 調整0のときの、赤線と文字の間隔(pt)。pptxの配置と同じ値
                let upperBase = layout == .compact ? 3.8 : 3.0, lowerBase = layout == .compact ? 5.0 : 2.4
                let lowerItems: [(FieldKind, String)] = demo.map { (.shutter, $0) }
                VStack(spacing: 0) {
                    Text("ILCE-7M4").font(.custom(model.fonts.latin, size: layout.fontSize(.camera) * scale))
                    Text("FE 24-70mm F2.8 GM II").font(.custom(model.fonts.latin, size: layout.fontSize(.lens) * scale))
                }
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, max(0, upperBase + Double(panel.upperGap) / 12700) * scale)
                .frame(width: max(10, panel.cameraBoxPt(layout)) * scale)
                .overlay(Rectangle().stroke(Color.secondary.opacity(0.5), style: StrokeStyle(lineWidth: 0.5, dash: [3, 2])))
                Rectangle().fill(Color(red: 1, green: 0.4, blue: 0))
                    .frame(width: max(10, Double(panel.lineW) / 12700) * scale, height: 1.5)
                Color.clear.frame(height: max(0, lowerBase + model.lineGap) * scale)
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(demo, id: \.self) { t in
                        Text(t).font(.custom(model.fonts.latin, size: 7.5 * scale))
                            .frame(minHeight: 7.5 * scale * 1.2 * model.lineSpacing, alignment: .leading)
                    }
                }
                .padding(.leading, Double(panel.lowerInsets.l) / 12700 * scale)        // pptxのテキストボックスの左余白(文字が赤線の左端に揃う)
                .frame(width: max(10, Double(layout == .compact ? demoW + 4 * 12700 + panel.lowerAdj : panel.lowerBox(lowerItems, layout: layout).w) / 12700) * scale, alignment: .leading)
                .overlay(Rectangle().stroke(Color.secondary.opacity(0.5), style: StrokeStyle(lineWidth: 0.5, dash: [3, 2])))
            }
            .foregroundStyle(Color(hex: model.style.textHex)).padding(.horizontal, 12).padding(.vertical, 10)
            .frame(maxWidth: .infinity).background(Color(hex: model.bgHex))
            .overlay(Rectangle().stroke(Color.secondary.opacity(0.4)))
            HStack {
                Button("標準に戻す") { model.lineSpacing = 1.0; model.lineGap = 0; model.upperGap = 0; model.lineWidth = 0; model.camWidth = 0; model.lowerWidth = 0 }
                Spacer()
            }
            Text("線の下の撮影情報(Shutter Speed / Aperture / ISO / 備考)は1つのテキストボックスにまとまっています。その中の行間と、赤線との間隔を指定します(間隔は上下を連動させても、別々に調整してもOK)。幅は、赤線・カメラ名とレンズ名・撮影情報のテキストボックスを、中心を保ったまま広げ縮めします(スライド上のpt。点線が各ボックスの範囲)。")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding()
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

/// アプリ情報(バージョン・アップデート・リンク)
struct AboutSettings: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 72, height: 72)
            Text("写真フォーラムPPTX").font(.title2).bold()
            Text("バージョン \(Updater.currentVersion)").foregroundStyle(.secondary)
            if let u = model.update {
                HStack {
                    Text("新しい版 v\(u.version) があります")
                    if model.updating { ProgressView().controlSize(.small) }
                    else { Button("今すぐ更新") { Task { await model.installUpdate() } }.buttonStyle(.borderedProminent) }
                }
            } else {
                HStack {
                    Button("アップデートを確認") { Task { await model.checkForUpdate(manual: true) } }
                    if !model.status.isEmpty { Text(model.status).font(.caption).foregroundStyle(.secondary) }
                }
            }
            Divider().padding(.vertical, 6)
            HStack {
                Button("新機能(更新履歴)") { openWindow(id: "whatsnew") }
                Button("使い方") { openWindow(id: "help") }
            }
            HStack {
                Button("不具合・要望を報告") { NSWorkspace.shared.open(Links.newIssue) }
                Button("GitHub リポジトリ") { NSWorkspace.shared.open(Links.repo) }
            }
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

/// Help → 新機能 から開く(全履歴)
struct WhatsNewWindow: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View { WhatsNewView(notes: ReleaseNotes.all) { dismiss() } }
}


/// スライダーをダブルクリックしたら初期値に戻す。
/// NSSliderはmouseDown後に内部のトラッキングループに入りmouseUpを消費する(ローカルモニタにも届かない)ため、
/// ループに入る前のleftMouseDownで検出し、イベントを握りつぶす(ツマミがクリック位置へ飛ばない)
struct DoubleClickReset: ViewModifier {
    @Binding var value: Double
    let initial: Double
    @State private var probe = ProbeView()

    func body(content: Content) -> some View {
        content
            .background(ProbeRep(view: probe))
            .onAppear {
                probe.onDoubleClick = { value = initial }
                probe.install()
            }
            .onDisappear { probe.uninstall() }
    }
}

final class ProbeView: NSView {
    var onDoubleClick: (() -> Void)?
    private var monitor: Any?
    func install() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] e in
            if let self, e.clickCount == 2, e.window === self.window, self.window != nil {
                let p = self.convert(e.locationInWindow, from: nil)
                if self.bounds.contains(p) { self.onDoubleClick?(); return nil }
            }
            return e
        }
    }
    func uninstall() { if let m = monitor { NSEvent.removeMonitor(m); monitor = nil } }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

struct ProbeRep: NSViewRepresentable {
    let view: ProbeView
    func makeNSView(context: Context) -> ProbeView { view }
    func updateNSView(_ v: ProbeView, context: Context) {}
}


/// ドラッグ中、スクロール領域の上端・下端にポインタを持っていくと自動でスクロールする。
/// SwiftUIのドラッグ(.draggable)は開始・終了を通知しないので、プレビュー生成時刻を目印に、
/// 左ボタンが押されている間だけマウス位置を見る。
struct DragAutoScroll: NSViewRepresentable {
    nonisolated(unsafe) static var startedAt: Date?
    @discardableResult static func began() -> Bool { startedAt = Date(); return true }

    func makeNSView(context: Context) -> NSView {
        let v = ScrollProbe()
        return v
    }
    func updateNSView(_ nsView: NSView, context: Context) {}

    final class ScrollProbe: NSView {
        private var timer: Timer?
        override func viewDidMoveToWindow() {
            timer?.invalidate()
            guard window != nil else { return }
            timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { [weak self] _ in self?.tick() }
            RunLoop.main.add(timer!, forMode: .common)   // ドラッグ中(トラッキングモード)も動かす
        }
        deinit { timer?.invalidate() }

        private func tick() {
            guard DragAutoScroll.startedAt != nil else { return }
            guard NSEvent.pressedMouseButtons & 1 != 0 else { DragAutoScroll.startedAt = nil; return }
            guard let sv = enclosingScrollView, let w = sv.window, let doc = sv.documentView else { return }
            let p = sv.convert(w.convertPoint(fromScreen: NSEvent.mouseLocation), from: nil)
            let b = sv.bounds
            guard p.x >= b.minX, p.x <= b.maxX else { return }
            let zone: CGFloat = 70, maxSpeed: CGFloat = 22
            let fromTop = sv.isFlipped ? p.y - b.minY : b.maxY - p.y
            let fromBottom = sv.isFlipped ? b.maxY - p.y : p.y - b.minY
            var dy: CGFloat = 0   // 正 = 下へ(内容を後ろへ)
            if fromTop < zone { dy = -maxSpeed * min(1, (zone - fromTop) / zone) }
            else if fromBottom < zone { dy = maxSpeed * min(1, (zone - fromBottom) / zone) }
            guard dy != 0 else { return }
            let clip = sv.contentView
            var o = clip.bounds.origin
            let step = doc.isFlipped ? dy : -dy
            o.y += step
            let maxY: CGFloat = max(0, doc.frame.height - clip.bounds.height)
            o.y = min(max(o.y, 0), maxY)
            clip.scroll(to: o)
            sv.reflectScrolledClipView(clip)
        }
    }
}


/// 写真のカメラ名・レンズ名の横のボタン。押すと、表示名と改行位置を直せるプレビューが開く
struct NameEditButton: View {
    @ObservedObject var photo: Photo
    let lens: Bool
    @State private var open = false
    var body: some View {
        Button { open = true } label: { Image(systemName: "eye") }
            .buttonStyle(.borderless).help(lens ? "レンズ名のプレビュー・表示名と改行位置の編集" : "カメラ名のプレビュー・表示名と改行位置の編集")
            .popover(isPresented: $open, arrowEdge: .bottom) { NameEditor(photo: photo, lens: lens) }
    }
}

/// スライドのプレビューを見ながら、この機種(レンズ)の表示名と改行位置を決める。
/// 編集は対応表に書かれて自動で保存され、次に同じ機種を読み込んだときにも使われる
struct NameEditor: View {
    @ObservedObject var photo: Photo
    let lens: Bool
    @EnvironmentObject var model: AppModel
    @State private var image: NSImage?
    @State private var editing = false

    private var key: String { (lens ? photo.exifLens : photo.exifCamera).trimmingCharacters(in: .whitespaces) }
    private var table: MapTable { lens ? model.lenses : model.cameras }
    /// 対応表の表示名(レンズは未登録ならEXIFの名前、カメラは未登録なら空)
    private var name: String { table.lookup(key) ?? (lens ? key : "") }

    private func setName(_ v: String) {
        if let i = table.entries.firstIndex(where: { $0.key.trimmingCharacters(in: .whitespaces).lowercased() == key.lowercased() }) {
            table.entries[i].value = v
        } else {
            table.entries.append(MapEntry(key: key, value: v))
        }
        if lens { photo.lens = v.isEmpty ? key : v }
        else { photo.camera = model.cameraFormat.text(model: key, name: v) }
    }

    @ViewBuilder private var breakPicker: some View {
        let base = (name.isEmpty ? key : name).replacingOccurrences(of: "\n", with: " ")
        let words = base.split(separator: " ").map(String.init)
        if words.count >= 2 {
            let current = name.firstIndex(of: "\n").map { name[..<$0].split(separator: " ").count } ?? 0
            Text("改行する位置").font(.caption).foregroundStyle(.secondary)
            Picker("", selection: Binding(get: { current }, set: { k in
                setName(k == 0 ? words.joined(separator: " ") : words[..<k].joined(separator: " ") + "\n" + words[k...].joined(separator: " "))
            })) {
                Text(lens ? "なし" : "自動(長いときだけ2行)").tag(0)
                ForEach(1..<words.count, id: \.self) { k in
                    Text(words[..<k].joined(separator: " ") + " ⏎ " + words[k...].joined(separator: " ")).tag(k)
                }
            }.pickerStyle(.radioGroup).labelsHidden()
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(lens ? "レンズ名" : "カメラ名").font(.headline)
            if key.isEmpty {
                Text("この写真にはEXIFの\(lens ? "レンズ名" : "型番")が無いので、対応表には保存されません。欄に直接入力してください").font(.caption).foregroundStyle(.secondary)
            } else {
                Text("EXIF: \(key)").font(.caption).foregroundStyle(.secondary)
                HStack {
                    Text("表示名").font(.caption)
                    BreakableTextField(placeholder: lens ? key : "例: α1 II", text: Binding(get: { name }, set: { setName($0) }), editing: $editing)
                }
                breakPicker
                if !lens {
                    Text("書式").font(.caption).foregroundStyle(.secondary)
                    Picker("", selection: $model.cameraFormat) {
                        ForEach(CameraFormat.allCases) { Text($0.label).tag($0) }
                    }.pickerStyle(.radioGroup).labelsHidden()
                        .onChange(of: model.cameraFormat) { _ in photo.camera = model.cameraFormat.text(model: key, name: table.lookup(key)) }
                }
                Text("編集は自動で保存され、次回から同じ機種にも使われます").font(.caption2).foregroundStyle(.secondary)
            }
            ZStack {
                Color.secondary.opacity(0.12)
                if let image { Image(nsImage: image).resizable().scaledToFit() } else { ProgressView() }
            }
            .aspectRatio(model.layout == .compact ? 0.155 * 16 / (0.32 * 9) : 16.0 / 9.0, contentMode: .fit)
            .frame(maxWidth: 300).frame(maxWidth: .infinity)
            .overlay(Rectangle().stroke(Color.secondary.opacity(0.4)))
        }
        .padding().frame(width: 360)
        .task(id: "\(photo.camera)|\(photo.lens)|\(model.layout)|\(model.bgHex)") {
            try? await Task.sleep(nanoseconds: 150_000_000)   // 入力中の連続更新をまとめる
            if Task.isCancelled { return }
            image = await LayoutPreview.render(model: model, layout: model.layout, twoUp: false, camera: photo.camera, lens: photo.lens, infoPanelOnly: true)
        }
    }
}
