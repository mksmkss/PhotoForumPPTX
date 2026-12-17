import SwiftUI
import AppKit

struct ReleaseNote: Identifiable {
    let version: String
    let items: [String]
    var image: String? = nil          // Resources/whatsnew/<image>.png
    var id: String { version }
}

/// 更新内容。新しい版を出すときは、先頭に1件足す(スクリーンショットは Resources/whatsnew/ に置く)
enum ReleaseNotes {
    static let all: [ReleaseNote] = [
        ReleaseNote(version: "2.7", items: [
            "スライドのカードをドラッグして並べ替えられるように(上辺・下辺に持っていくと自動でスクロール)",
            "スライドの移動・削除を ⌘Z / ⇧⌘Z で取り消し・やり直し(文字入力中は、その入力欄の取り消しを優先)",
            "pptx の保存名に日付を追加(写真投稿フォーラム_2026-12-17.pptx)",
            "設定のレイアウトで、カメラ名・レンズ名の改行位置と書式をプレビューしながら選べるように。カメラ・レンズごとの指定も可能",
            "写真のカメラ欄・レンズ欄の横の👁ボタンから、プレビューを見ながら表示名・改行位置をその場で編集(対応表に自動保存。同じ機種・レンズの他の写真にも反映)",
            "コンパクトレイアウトで、赤線・カメラ名・撮影情報の幅をそろえ、カメラ名が長いときは文字を自動で縮小。レンズがないときはカメラ名を赤線に寄せ、1枚・2枚組とも右端の余白を調整",
        ]),
        ReleaseNote(version: "2.6", items: [
            "macOS 15 (Sequoia) で、「行間」タブのスライダーをダブルクリックしても初期値に戻らなかったのを、あらためて修正",
        ]),
        ReleaseNote(version: "2.5", items: [
            "macOS 15 (Sequoia) で、「行間」タブのスライダーをダブルクリックしても初期値に戻らなかったのを修正",
        ]),
        ReleaseNote(version: "2.4", items: [
            "「行間」タブのスライダーをダブルクリックすると、そのスライダーが初期値に戻るように",
            "赤線の上(カメラ・レンズ)の空きが、下(撮影情報)より狭く見えていたのを修正",
        ]),
        ReleaseNote(version: "2.3", items: [
            "設定(⌘,)の「行間」タブに、赤線の長さ・カメラ名とレンズ名のボックス幅・撮影情報のボックス幅の調整を追加(中心を保ったまま広げ縮めできます)",
            "赤線との間隔を、赤線の上(カメラ・レンズ)と下(撮影情報)で、連動させても別々にでも調整できるように",
        ], image: "widths"),
        ReleaseNote(version: "2.2", items: [
            "設定(⌘,)の「一般」に「スライドのサイズ」を追加。25.4×14.29cm(標準)のほか、50.8×28.58cm、101.6×57.15cm を選べます。写真・文字・線は同じ比率で拡大されます",
        ]),
        ReleaseNote(version: "2.1", items: [
            "カメラ名とレンズ名を、1つのテキストボックスにまとめました(見た目は今までどおり)",
            "赤線の下の撮影情報ボックスを赤線の中心に揃え、「Shutter Speed: 1/1,250 sec」のようにシャッタースピードが4桁でも「sec」が次の行に落ちないように",
        ]),
        ReleaseNote(version: "2.0", items: [
            "写真2枚を1スライドに並べる「2段組み」に対応。写真のサムネイルをドラッグして、左右に並べたり順番を入れ替えたりできます",
            "スライドの背景色を設定(⌘,)で変更可能。黒・ライトグレー、カラーパネルでRGB/CMYKなど自由に指定でき、文字色は自動で白/黒に",
            "設定に「レイアウト」を追加。情報欄を「フォーラム標準」と「コンパクト」(カメラ名大・レンズ名と露出を小さくまとめた形)から選べます。プレビュー付き",
            "書き出したらpptxを自動で開くように(設定でオフにできます)",
        ], image: "twoup"),
        ReleaseNote(version: "1.6", items: [
            "赤線の下の撮影情報(SS・F値・ISO・備考)を、1つのテキストボックスにまとめました",
            "設定(⌘,)に「行間」を追加。デモテキストを見ながらボックス内の行間を調整できます",
            "設定に「情報」タブを追加(バージョン・アップデート確認・GitHubへのリンク)",
            "欧文フォントの初期値を Arial に変更(すでに選んだフォントはそのまま)",
        ], image: "spacing"),
        ReleaseNote(version: "1.5", items: [
            "アップデート後に「新機能」を表示するようになりました(このウィンドウ)",
            "メニュー Help → 新機能 で、いつでも見返せます",
            "カメラ名の既定値を拡充(RX100 / RX10 / RX1 / RX0 / FX シリーズなど)",
        ]),
        ReleaseNote(version: "1.4", items: [
            "設定(⌘,)にフォントの選択を追加。欧文と和文を別々に選べます",
        ], image: "fonts"),
        ReleaseNote(version: "1.3", items: [
            "Help メニューに「使い方」と、GitHub Issue(不具合・要望)への導線を追加",
        ], image: "help"),
        ReleaseNote(version: "1.2", items: [
            "起動時に新しい版を確認し、バナーの「今すぐ更新」ボタンだけで更新できるように",
        ]),
        ReleaseNote(version: "1.1", items: [
            "焦点距離を右カラム中央に大きく表示",
            "赤線の下(SS・F値・ISO)を左寄せに",
            "備考欄(*Step Crop など)を追加。デジタルズームで撮った写真は自動入力",
            "レンズ名の既定値に Sonnar T* 35mm f/2.0 を追加",
        ]),
    ]

    /// last より新しく、current 以下の版(新しい順)
    static func between(_ last: String, _ current: String) -> [ReleaseNote] {
        all.filter { ReleaseCheck.isNewer($0.version, than: last) && !ReleaseCheck.isNewer($0.version, than: current) }
    }
}

struct WhatsNewView: View {
    let notes: [ReleaseNote]
    var onClose: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(spacing: 10) {
                        Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 44, height: 44)
                        VStack(alignment: .leading) {
                            Text("新機能").font(.title).bold()
                            Text("v\(notes.first?.version ?? "") にアップデートしました").foregroundStyle(.secondary)
                        }
                    }
                    ForEach(notes) { n in
                        VStack(alignment: .leading, spacing: 6) {
                            Text("v\(n.version)").font(.headline)
                            ForEach(n.items, id: \.self) { Text("・" + $0).fixedSize(horizontal: false, vertical: true) }
                            if let name = n.image, let img = Self.image(name) {
                                Image(nsImage: img).resizable().scaledToFit()
                                    .frame(maxWidth: 460)
                                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.4)))
                                    .padding(.top, 4)
                            }
                        }
                    }
                }
                .padding(24).frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            HStack { Spacer(); Button("OK", action: onClose).keyboardShortcut(.defaultAction) }.padding(12)
        }
        .frame(width: 540, height: 560)
    }

    static func image(_ name: String) -> NSImage? {
        Bundle.main.url(forResource: name, withExtension: "png", subdirectory: "whatsnew").flatMap { NSImage(contentsOf: $0) }
    }
}
