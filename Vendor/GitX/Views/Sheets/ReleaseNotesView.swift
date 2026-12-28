import SwiftUI

struct ReleaseNoteBlock {
    enum Style: Equatable {
        case paragraph, heading(Int), item(String, depth: Int), quote, code, divider
    }

    let style: Style
    let text: AttributedString

    static func parse(_ notes: String, version: String) -> [Self] {
        let source = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !source.isEmpty else { return [] }
        let fallback = Self(style: .paragraph, text: AttributedString(source))
        guard let document = try? AttributedString(markdown: source) else { return [fallback] }

        // Group by block intent so emphasis and links stay inside their paragraph.
        var blocks = [Self]()
        for (intent, range) in document.runs[\.presentationIntent] {
            var text = AttributedString(document[range])
            text.presentationIntent = nil
            for run in text.runs.reversed() {
                if run.inlinePresentationIntent?.contains(.softBreak) == true {
                    text.replaceSubrange(run.range, with: AttributedString("\n"))
                }
            }
            let kinds = intent?.components.map(\.kind) ?? []
            let style: Style
            switch kinds.first {
            case .header(let level):
                style = .heading(level)
            case .thematicBreak:
                style = .divider
            case .codeBlock:
                style = .code
            default:
                let items = kinds.compactMap { kind -> Int? in
                    if case .listItem(let ordinal) = kind { return ordinal }
                    return nil
                }
                if let ordinal = items.first {
                    let ordered = kinds.first { $0 == .orderedList || $0 == .unorderedList } == .orderedList
                    style = .item(ordered ? "\(ordinal)." : "•", depth: items.count - 1)
                } else {
                    style = kinds.contains(.blockQuote) ? .quote : .paragraph
                }
            }
            blocks.append(Self(style: style, text: text))
        }

        // The sheet already shows the version. Keep standalone or descriptive titles.
        if blocks.count > 1, blocks[0].style == .heading(1),
           String(blocks[0].text.characters) == "GitX v\(version)" {
            blocks.removeFirst()
        }
        return blocks.isEmpty ? [fallback] : blocks
    }
}

struct ReleaseNotesView: View {
    @Environment(\.appLanguage) private var lang
    let notes: String
    let version: String

    var body: some View {
        let blocks = ReleaseNoteBlock.parse(notes, version: version)
        VStack(alignment: .leading, spacing: 8) {
            if blocks.isEmpty {
                Text(lang.t("此版本未填写更新日志。", "No release notes provided for this version."))
                    .foregroundStyle(.secondary)
            }
            ForEach(blocks.indices, id: \.self) { index in
                row(blocks[index], first: index == 0)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(.system(size: 13))
        .lineSpacing(3)
        .textSelection(.enabled)
        .environment(\.openURL, OpenURLAction { url in
            ["https", "http"].contains(url.scheme?.lowercased() ?? "") ? .systemAction : .discarded
        })
    }

    @ViewBuilder
    private func row(_ block: ReleaseNoteBlock, first: Bool) -> some View {
        let text = Text(block.text)
        switch block.style {
        case .heading(let level):
            text
                .font(.system(size: level == 1 ? 18 : level == 2 ? 16 : 14,
                              weight: level <= 2 ? .bold : .semibold, design: .rounded))
                .padding(.top, first ? 0 : level <= 2 ? 10 : 4)
                .accessibilityAddTraits(.isHeader)
        case .item(let marker, let depth):
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(verbatim: marker)
                    .fontWeight(.semibold)
                    .foregroundStyle(Color.accentColor)
                    .frame(minWidth: 12, alignment: .trailing)
                text
            }
            .padding(.leading, CGFloat(min(depth, 5)) * 16)
        case .divider:
            GlassHairlineDivider().padding(.vertical, 4)
        case .quote:
            text.foregroundStyle(.secondary)
                .padding(.leading, 10)
                .overlay(alignment: .leading) { Capsule().fill(Color.accentColor.opacity(0.6)).frame(width: 3) }
        case .code:
            text.font(.system(size: 12, design: .monospaced))
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 7))
        case .paragraph:
            text
        }
    }
}
