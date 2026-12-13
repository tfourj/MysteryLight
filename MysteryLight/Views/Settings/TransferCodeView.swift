import CoreImage.CIFilterBuiltins
import LocalAuthentication
import SwiftUI

/// QR code that moves the current identity to another phone with MysteryLight.
struct TransferCodeView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @State private var image: CGImage?
    @State private var error: String?

    var body: some View {
        SheetScaffold(title: "Transfer identity") {
            ScrollView {
                VStack(spacing: 20) {
                    code
                    if let address = model.identity?.address {
                        Text(Format.shortAddress(address))
                            .font(.subheadline.monospaced())
                            .foregroundStyle(Color.textSecondary)
                    }
                    Text("Scan it in MysteryLight on the other phone, under Import identity. Anyone who scans it can use this identity and its balance.")
                        .font(.footnote)
                        .foregroundStyle(Color.textTertiary)
                        .multilineTextAlignment(.center)
                }
                .padding(20)
            }
        }
        .task { await load() }
    }

    @ViewBuilder
    private var code: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 20)
                .fill(Color.white)
            if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .interpolation(.none)
                    .scaledToFit()
                    .padding(18)
                    // Hidden in the app switcher and while something covers the app.
                    .blur(radius: scenePhase == .active ? 0 : 24)
            } else if let error {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(Color.danger)
                    .multilineTextAlignment(.center)
                    .padding()
            } else {
                ProgressView()
                    .tint(Color.black)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .frame(maxWidth: 340)
    }

    private func load() async {
        do {
            image = Self.qrImage(try await model.transferCode())
            if image == nil {
                error = "Could not draw the code."
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    private static func qrImage(_ text: String) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)) else {
            return nil
        }
        return CIContext().createCGImage(output, from: output.extent)
    }
}

/// Asks for Face ID, Touch ID or the passcode. Passes on a phone without a passcode.
enum OwnerCheck {
    static func confirm(reason: String) async -> Bool {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            return error?.code == LAError.passcodeNotSet.rawValue
        }
        return (try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) ?? false
    }
}
