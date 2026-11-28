import FolioCore
import Foundation

enum DemoLibrary {
    static func make(now: Date = .now) -> LibrarySnapshot {
        let field = Subscription(title: "Fieldnotes", url: nil, category: "暮らしと文化", symbol: "leaf.fill", tint: .green)
        let margins = Subscription(title: "余白通信", url: nil, category: "暮らしと文化", symbol: "cup.and.saucer.fill", tint: .gold)
        let culture = Subscription(title: "カルチャーレター", url: nil, category: "暮らしと文化", symbol: "sparkle", tint: .rose)
        let lines = Subscription(title: "輪郭", url: nil, category: "デザインと技術", symbol: "square.on.square", tint: .orange)
        let tech = Subscription(title: "テック便り", url: nil, category: "デザインと技術", symbol: "terminal", tint: .blue)
        let craft = Subscription(title: "Craft Journal", url: nil, category: "デザインと技術", symbol: "scribble.variable", tint: .purple)

        func article(_ source: Subscription, _ id: String, _ title: String, _ summary: String, _ body: String,
                     hours: Double, read: Bool = false, saved: Bool = false,
                     author: String? = nil, image: String? = nil) -> Article {
            let date = now.addingTimeInterval(-hours * 3_600)
            return Article(subscriptionID: source.id,
                           entry: .init(id: id, title: title, summary: summary, content: body,
                                        author: author, publishedAt: date),
                           receivedAt: date, isRead: read, isSaved: saved, localImage: image)
        }

        return LibrarySnapshot(subscriptions: [field, margins, culture, lines, tech, craft], articles: [
            article(field, "forest-valley", "森の奥で、時間がほどける",
                    "霧に包まれた屋久島の森を歩く。足を止めて初めて聞こえてきた、森の朝の音について。",
                    """
                    まだ空が白みはじめたばかりのころ、森へ入った。雨はもう上がっていたが、木々の高いところでは、枝から枝へ水滴が伝っていた。歩くたびに足もとで落ち葉がわずかに沈む。谷の向こうは霧で見えなかった。

                    しばらく歩いてから、道の脇に腰を下ろした。耳を澄ませると、先ほどまで一つに聞こえていた水音が、遠くの沢と、すぐそばの葉から落ちる雫に分かれた。森の音が変わったのではなく、こちらの歩みが止まっただけだった。

                    霧の薄いところから、ゆっくりと尾根の形が見えてくる。戻るころには靴は濡れていたが、朝のことは、景色よりも音の順番で思い出せる。
                    """, hours: 1, read: true, author: "Folio サンプル編集部", image: "forest-valley.jpg"),
            article(lines, "design-space", "余白から始めるデザイン",
                    "文字を置く前に、何を置かないかを決める。読みやすい紙面のための三つの視点。",
                    "紙面の端から本文までの距離を広げると、目はまず見出しに向かう。余白は面積であると同時に、読む順番を作る手がかりだ。\n\n見出しと本文の間隔、行と行の間隔、段落同士の間隔を別々に試すと、どの余白が何に効いているのかが見えやすくなる。",
                    hours: 2),
            article(tech, "local-software", "ローカルファーストの現在地",
                    "ネットワークの外でも使えるソフトウェアを設計するために、データの置き場所から考える。",
                    "ネット接続が途切れるたびに作業が止まる道具は、安心して持ち歩きにくい。初めに端末内のデータだけで成り立つ操作を洗い出すと、次に同期すべきものも絞り込める。\n\n保存と同期の結果が食い違う場合は、それぞれの状態を区別して画面に出すと復旧しやすい。",
                    hours: 4),
            article(margins, "morning-ritual", "朝の支度と、一杯のコーヒー",
                    "お湯を沸かす数分間に、昨日から持ち越した考えが少しずつまとまっていく。",
                    "豆を挽いている間は、手を止める理由がない。湯が沸くまでの短い間に、今日忘れたくないことを紙に一つだけ書き留める。朝の台所では、それだけで次の作業に取りかかれる。",
                    hours: 7, saved: true),
            article(craft, "lasting-tools", "手に馴染む道具をつくる",
                    "工房で磨かれた木の柄に触れながら、毎日使いたくなる道具の共通点を探る。",
                    "工房で木の柄を握り比べると、断面の角度がわずかに違うだけで指の力の入り方が変わった。木目に沿って最後の一削りを入れ、手を伸ばす動きを何度も確かめる。",
                    hours: 24, read: true, saved: true),
            article(culture, "small-bookshops", "街角の小さな本屋をめぐる",
                    "棚の端から次の棚へ。店主が選んだ本の並びに、街の輪郭が浮かんでくる。",
                    "大通りから一本入ったところに、文庫を中心に並べる店がある。近所の喫茶店を扱った本の隣に、同じ通りを舞台にした小説が置いてあった。店を出たあと、いつもの通りを少し長く歩いた。",
                    hours: 26),
            article(field, "river-light", "川辺で冬の光を待つ",
                    "日が短くなる季節、川面に光が差し込むほんの数分を観察する。",
                    "橋の陰から眺める川は、午後の早いうちは鈍い銀色をしている。光が建物の隙間まで進むと、その銀色がほどけ、水の流れが見えるようになった。",
                    hours: 31),
            article(lines, "tiny-type", "小さな文字のための書体選び",
                    "注釈やキャプションに合う書体を、同じ本文と組み合わせて見比べる。",
                    "小さくしたときに見え方が変わる字は、同じ文章の中で続けて試すと気づきやすい。太さだけでなく、字間と行送りも一緒に比べた。",
                    hours: 43),
            article(craft, "timber", "木目を読む",
                    "一枚の板を裏返すたび、違う道具のかけ方が見えてくる。",
                    "面を斜めから照らすと、鉋を入れた跡に沿って木目の向きが見えた。手順を急がず、板の端から少しずつ進める。",
                    hours: 48),
            article(tech, "web-archives", "個人サイトを長く残す",
                    "移し替えやすい構成から、十年後にも読めるページについて考える。",
                    "文章の原本を公開用の仕組みから取り出せる場所に置く。公開先を変えるときに、見出しと本文だけでもしっかり移せるようにしておく。",
                    hours: 58)
        ])
    }
}
