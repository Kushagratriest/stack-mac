import Cocoa
import SwiftUI

// MARK: - Share sheet (460 × 132): Orbit's Share opens it. Six real destinations, cascading in 40 ms apart.

struct IsleShareCard: View {
    @ObservedObject var x = IsleExtras.shared
    var k: CGFloat, h: CGFloat
    var pick: (String) -> Void = { _ in }, cancel: () -> Void = {}
    static let targets: [(id: String, label: String, glyph: String, color: UInt32)] = [
        ("airdrop", "AirDrop", "airdrop", 0x0a84ff), ("messages", "Messages", "message", 0x34c759), ("mail", "Mail", "mail", 0x1a8cff),
        ("whatsapp", "WhatsApp", "whatsapp", 0x25d366), ("discord", "Discord", "headset", 0x5865f2), ("link", "Copy", "link", 0x8e8e93)]
    var body: some View {
        let files = x.shareFiles
        VStack(spacing: 0) {
            HStack {
                HStack(spacing: 8 * k) {
                    if let f = files.first { IsleFileIcon(file: f, size: 20 * k) }
                    Text("Share \(files.count == 1 ? files[0].url.lastPathComponent : "\(files.count) files")")
                        .font(.system(size: 14 * k, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                }
                Spacer()
                Button(action: cancel) {
                    Text("Cancel").font(.system(size: 12 * k, weight: .semibold)).padding(.horizontal, 10 * k).padding(.vertical, 3 * k)
                        .background(Capsule().fill(IsleTint.hex(0x767680, 0.34)))
                }.buttonStyle(.plain)
            }
            .frame(height: 24 * k).fx()
            Spacer(minLength: 0)
            HStack {
                ForEach(Array(Self.targets.enumerated()), id: \.element.id) { i, t in
                    Button { pick(t.id) } label: {
                        VStack(spacing: 6 * k) {
                            Glyph(name: t.glyph, size: 22 * k, color: .white)
                                .frame(width: 46 * k, height: 46 * k)
                                .background(RoundedRectangle(cornerRadius: 14 * k).fill(LinearGradient(colors: [IsleTint.hex(t.color).mix(.white, 0.84), IsleTint.hex(t.color)], startPoint: .top, endPoint: .bottom))
                                    .shadow(color: IsleTint.hex(t.color).opacity(0.8), radius: 6 * k, y: 6 * k))
                            Text(t.label).font(.system(size: 11 * k, weight: .semibold)).foregroundStyle(IsleTint.label(0.85))
                        }.frame(width: 62 * k)
                    }
                    .buttonStyle(IsleHoverChip(color: .white))
                    .modifier(IsleFx(delay: 0.08 + Double(i) * 0.04))
                    if i < Self.targets.count - 1 { Spacer(minLength: 0) }
                }
            }
        }
        .padding(.vertical, 16 * k).padding(.horizontal, 22 * k)
        .frame(height: h)
    }
}
