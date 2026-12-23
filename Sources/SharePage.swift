import AppKit

/// Page de partage d'une session : la dernière vidéo (zoomée si elle existe), ses sous-titres et ses chapitres,
/// les diapos présentées avec leurs notes, et le dernier bilan de répétition. Un dossier autonome
/// (« index.html » + fichiers) à envoyer, compresser ou mettre en ligne ; rien n'est publié.
enum SharePage {
    struct Material {
        var title: String
        var video: URL?
        var subtitles: URL?
        var chapters: String?
        var slides: [Slide]
        var rehearsal: String?
    }

    static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    /// Markdown en ligne minimal : **gras**, *italique*, `code`.
    static func inline(_ text: String) -> String {
        var html = escape(text)
        html = html.replacingOccurrences(of: "\\*\\*(.+?)\\*\\*", with: "<strong>$1</strong>", options: .regularExpression)
        html = html.replacingOccurrences(of: "(?<![*\\w])\\*(?!\\s)(.+?)\\*", with: "<em>$1</em>", options: .regularExpression)
        html = html.replacingOccurrences(of: "`(.+?)`", with: "<code>$1</code>", options: .regularExpression)
        return html
    }

    /// Sous-titres SRT → WebVTT (lisible par le lecteur vidéo du navigateur).
    static func vtt(fromSRT srt: String) -> String {
        "WEBVTT\n\n" + srt.replacingOccurrences(of: "(\\d{2}:\\d{2}:\\d{2}),(\\d{3})", with: "$1.$2", options: .regularExpression)
    }

    /// « 1:02 » ou « 1:02:03 » → secondes.
    static func seconds(_ stamp: String) -> Int? {
        let parts = stamp.split(separator: ":").compactMap { Int($0) }
        guard parts.count >= 2, parts.count == stamp.split(separator: ":").count else { return nil }
        return parts.reduce(0) { $0 * 60 + $1 }
    }

    /// Chapitres et résumé (Markdown) → HTML ; les heures « 1:02 Titre » deviennent des liens vers ce moment.
    static func chaptersHTML(_ markdown: String) -> String {
        var html: [String] = []
        var inList = false
        func close() { if inList { html.append("</ul>"); inList = false } }
        for raw in markdown.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { close(); continue }
            if line.hasPrefix("#") {
                close()
                html.append("<h3>\(inline(line.drop(while: { $0 == "#" }).trimmingCharacters(in: .whitespaces)))</h3>")
            } else if let match = line.range(of: "^(\\d{1,2}:\\d{2}(:\\d{2})?)\\s+", options: .regularExpression),
                      let s = seconds(line[match].trimmingCharacters(in: .whitespaces)) {
                if !inList { html.append("<ul class=\"chapters\">"); inList = true }
                let stamp = line[match].trimmingCharacters(in: .whitespaces)
                html.append("<li><a href=\"#\" data-t=\"\(s)\">\(stamp)</a> \(inline(String(line[match.upperBound...])))</li>")
            } else if line.hasPrefix("- ") || line.hasPrefix("* ") {
                if !inList { html.append("<ul>"); inList = true }
                html.append("<li>\(inline(String(line.dropFirst(2))))</li>")
            } else {
                close()
                html.append("<p>\(inline(line))</p>")
            }
        }
        close()
        return html.joined(separator: "\n")
    }

    /// Le contenu d'une diapo : listes, code, tableaux, et les schémas en images dans la page.
    static func blocksHTML(_ blocks: [SlideBlock]) -> String {
        var html = "", items: [String] = []
        func close() { if !items.isEmpty { html += "<ul>" + items.joined() + "</ul>"; items = [] } }
        for block in blocks {
            switch block {
            case .gap: continue
            case .text(let text, _, _): items.append("<li>\(inline(text))</li>"); continue
            case .heading(let text): close(); html += "<h3>\(inline(text))</h3>"
            case .code(let lines): close(); html += "<pre>\(escape(lines.joined(separator: "\n")))</pre>"
            case .table(let table):
                close()
                func row(_ cells: [AttributedString], _ tag: String) -> String {
                    "<tr>" + zip(cells, table.sides).map { cell, side in
                        "<\(tag) style=\"text-align:\(side == .left ? "left" : side == .right ? "right" : "center")\">\(escape(String(cell.characters)))</\(tag)>"
                    }.joined() + "</tr>"
                }
                html += "<table>" + row(table.head, "th") + table.rows.map { row($0, "td") }.joined() + "</table>"
            case .visual(let visual, let code):
                close()
                let image = Thread.isMainThread ? MainActor.assumeIsolated { VisualExport.image(visual) } : nil
                if let image, let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) {
                    html += "<img class=\"visual\" width=\"\(image.width / 2)\" alt=\"\(escape(visual.title.isEmpty ? visual.kind : visual.title))\" src=\"data:image/png;base64,\(png.base64EncodedString())\">"
                } else { html += "<pre>\(escape(code))</pre>" }
            }
        }
        close()
        return html
    }

    static func slidesHTML(_ slides: [Slide]) -> String {
        slides.enumerated().map { i, slide in
            var parts = ["<section class=\"slide\"><div class=\"num\">\(i + 1) / \(slides.count)</div>"]
            if let title = slide.title { parts.append(slide.isTitleOnly ? "<h2 class=\"cover\">\(inline(title))</h2>" : "<h2>\(inline(title))</h2>") }
            parts.append(blocksHTML(slide.blocks))
            if !slide.notes.isEmpty {
                parts.append("<details><summary>\(String(localized: "Notes de l'orateur"))</summary><p>\(slide.notes.map(inline).joined(separator: "<br>"))</p></details>")
            }
            return parts.joined() + "</section>"
        }.joined(separator: "\n")
    }

    static func html(_ m: Material, videoName: String?, subtitlesName: String?) -> String {
        var body: [String] = []
        if let videoName {
            let track = subtitlesName.map { "<track kind=\"subtitles\" srclang=\"fr\" label=\"Français\" src=\"\(escape($0))\" default>" } ?? ""
            body.append("<video id=\"v\" controls playsinline preload=\"metadata\" src=\"\(escape(videoName))\">\(track)</video>")
        }
        if let chapters = m.chapters { body.append("<div class=\"card\">\(chaptersHTML(chapters))</div>") }
        if !m.slides.isEmpty { body.append("<h2 class=\"part\">\(String(localized: "Diapos"))</h2>\n" + slidesHTML(m.slides)) }
        if let rehearsal = m.rehearsal { body.append("<h2 class=\"part\">\(String(localized: "Répétition"))</h2><div class=\"card\">\(chaptersHTML(rehearsal))</div>") }
        return """
            <!doctype html><html lang="\(AppLanguage.isEnglish ? "en" : "fr")"><head><meta charset="utf-8">
            <meta name="viewport" content="width=device-width,initial-scale=1"><title>\(escape(m.title))</title>
            <style>:root{color-scheme:dark}body{margin:0;background:#0a0a10;color:#ececf3;font:17px/1.55 -apple-system,system-ui,sans-serif}
            main{max-width:920px;margin:0 auto;padding:40px 20px 80px}h1{font-size:34px;margin:0 0 6px;letter-spacing:-.02em}
            .sub{color:#9a9ab0;margin-bottom:26px}video{width:100%;border-radius:18px;background:#000;box-shadow:0 20px 60px #0008}
            .card{background:#14141d;border:1px solid #ffffff14;border-radius:18px;padding:6px 22px;margin:22px 0}
            h2.part{margin:44px 0 14px;font-size:22px}.slide{background:linear-gradient(160deg,#171723,#101018);border:1px solid #ffffff12;
            border-radius:20px;padding:26px 30px;margin:14px 0;position:relative}.slide h2{margin:0 0 10px;font-size:24px}
            .slide h2.cover{font-size:32px;text-align:center;padding:30px 0}.num{position:absolute;right:20px;top:16px;color:#77778c;font-size:13px}
            details{margin-top:12px;color:#b8b8cc}summary{cursor:pointer;color:#a98cff}code{background:#ffffff14;padding:1px 6px;border-radius:6px}
            pre{background:#ffffff0d;padding:14px 16px;border-radius:12px;overflow:auto}img.visual{display:block;max-width:100%;height:auto;margin:16px auto 4px;border-radius:14px}
            table{border-collapse:collapse;width:100%;margin:14px 0}th,td{padding:9px 12px;border-bottom:1px solid #ffffff14}th{background:#ffffff0f}
            ul.chapters{list-style:none;padding:0}ul.chapters a{color:#7cf9ff;text-decoration:none;font-variant-numeric:tabular-nums;margin-right:8px}
            footer{color:#66667a;font-size:13px;margin-top:50px}</style></head><body><main>
            <h1>\(escape(m.title))</h1><div class="sub">\(String(localized: "Session préparée avec Touch Present"))</div>
            \(body.joined(separator: "\n"))
            <footer>\(String(localized: "Page créée par Touch Present · tous les fichiers sont dans ce dossier."))</footer></main>
            <script>document.querySelectorAll('a[data-t]').forEach(a=>a.onclick=e=>{e.preventDefault();const v=document.getElementById('v');
            if(v){v.currentTime=+a.dataset.t;v.play();window.scrollTo({top:0,behavior:'smooth'})}})</script></body></html>
            """
    }

    /// Ce qui est disponible pour la dernière session.
    static func gather() -> Material {
        var video = VideoStudio.latestRecording
        var subtitles: URL?
        var chapters: String?
        if let original = video {
            let srt = original.deletingPathExtension().appendingPathExtension("srt")
            if FileManager.default.fileExists(atPath: srt.path) { subtitles = srt }
            let notes = VideoStudio.derived(original, "chapitres", ext: "md")
            if let text = try? String(contentsOf: notes, encoding: .utf8) {
                // La fiche sans le titre ni la transcription complète.
                let kept = text.components(separatedBy: "### Transcription").first ?? text
                chapters = kept.components(separatedBy: "\n").filter { !$0.hasPrefix("# ") && !$0.hasPrefix("_Chapitres") }.joined(separator: "\n")
            }
            // La version zoomée garde le même minutage : elle la remplace si elle existe.
            let zoomed = VideoStudio.derived(original, "zoom")
            if FileManager.default.fileExists(atPath: zoomed.path) { video = zoomed }
        }
        let slides = SlideShow.shared.lastMarkdown.map(SlideParser.parse) ?? []
        let reports = ((try? FileManager.default.contentsOfDirectory(at: RehearsalCoach.folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "md" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        let rehearsal = reports.last.flatMap { try? String(contentsOf: $0, encoding: .utf8) }
            .map { $0.components(separatedBy: "\n").filter { !$0.hasPrefix("# ") }.joined(separator: "\n") }
        let title = slides.first?.title ?? video.map { $0.deletingPathExtension().lastPathComponent } ?? String(localized: "Ma session")
        return Material(title: title, video: video, subtitles: subtitles, chapters: chapters, slides: slides, rehearsal: rehearsal)
    }

    /// Crée le dossier de partage et renvoie sa page.
    static func build(_ m: Material, in parent: URL = ScreenRecorder.folder, date: Date = Date()) throws -> URL {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd 'à' HH.mm"
        let folder = parent.appendingPathComponent("Partage \(f.string(from: date))", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var videoName: String?
        if let video = m.video {
            videoName = "video.mp4"
            let target = folder.appendingPathComponent("video.mp4")
            try? FileManager.default.removeItem(at: target)
            // Sur APFS, la copie est un clone : instantanée, sans place en plus.
            try FileManager.default.copyItem(at: video, to: target)
        }
        var subtitlesName: String?
        if videoName != nil, let srtURL = m.subtitles, let srt = try? String(contentsOf: srtURL, encoding: .utf8) {
            subtitlesName = "sous-titres.vtt"
            try vtt(fromSRT: srt).write(to: folder.appendingPathComponent("sous-titres.vtt"), atomically: true, encoding: .utf8)
        }
        let page = folder.appendingPathComponent("index.html")
        try html(m, videoName: videoName, subtitlesName: subtitlesName).write(to: page, atomically: true, encoding: .utf8)
        return page
    }

    static func create() {
        let material = gather()
        guard material.video != nil || !material.slides.isEmpty || material.rehearsal != nil else {
            Toast.show(icon: "square.and.arrow.up", title: String(localized: "Page de partage"),
                       message: String(localized: "Rien à partager pour l'instant : enregistrez une vidéo ou présentez un diaporama."), autoHide: 5)
            return
        }
        do {
            let page = try build(material)
            Toast.show(icon: "square.and.arrow.up", title: String(localized: "Page de partage prête"),
                       message: String(localized: "Un dossier à envoyer ou mettre en ligne : \(page.deletingLastPathComponent().lastPathComponent)"),
                       primary: (String(localized: "Ouvrir"), { NSWorkspace.shared.open(page) }),
                       secondary: (String(localized: "Afficher"), { NSWorkspace.shared.activateFileViewerSelecting([page.deletingLastPathComponent()]) }),
                       autoHide: 12)
        } catch {
            Toast.show(icon: "exclamationmark.triangle", title: String(localized: "Page de partage"), message: error.localizedDescription, autoHide: 6)
        }
    }
}
