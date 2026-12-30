import SwiftUI
import UIKit

// "TV MODE" row: shows the address a laptop on the same Wi-Fi opens to see the live dashboard. Tap to copy.
// Shown in the host/solo lobby and in the pause sheet.

struct UITVModeRow: View {
    @ObservedObject private var tv = NetTV.shared
    @State private var copied = false

    var body: some View {
        VStack(spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: "tv.fill").font(.system(size: 14, weight: .bold)).foregroundColor(UITheme.orange)
                Text("TV MODE").font(UITheme.font(13)).foregroundColor(UITheme.orange)
            }
            if let a = tv.address {
                Text("Show stats on a TV: open this on a laptop on the same Wi-Fi")
                    .font(UITheme.font(11, .semibold)).foregroundColor(.white.opacity(0.6)).multilineTextAlignment(.center)
                Button {
                    UIPasteboard.general.string = a
                    UIHaptic.light()
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { copied = false }
                } label: {
                    Text(copied ? "COPIED!" : a.replacingOccurrences(of: "http://", with: ""))
                        .font(UITheme.font(24)).foregroundColor(.white)
                        .lineLimit(1).minimumScaleFactor(0.5)
                        .padding(.horizontal, 14).padding(.vertical, 6)
                        .background(Capsule().fill(Color.white.opacity(0.12)))
                }
                .buttonStyle(.plain)
                Text("http://" + a.replacingOccurrences(of: "http://", with: "") + "  (tap to copy)")
                    .font(UITheme.font(10, .semibold)).foregroundColor(.white.opacity(0.4)).lineLimit(1).minimumScaleFactor(0.6)
            } else {
                Text("Connect to Wi-Fi to use TV mode")
                    .font(UITheme.font(14, .bold)).foregroundColor(.white.opacity(0.7))
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8).padding(.horizontal, 12)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(UITheme.cardHi))
        .onAppear { tv.refreshAddress() }
    }
}
