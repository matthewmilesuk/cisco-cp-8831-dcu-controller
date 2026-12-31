// Draws the app icon: swift scripts/icon.swift OUTPUT.png
import AppKit
import SwiftUI

struct Icon: View {
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 188, style: .continuous)
        VStack(spacing: 54) {
            RoundedRectangle(cornerRadius: 62, style: .continuous)
                .fill(LinearGradient(colors: [Color(red: 0.58, green: 0.82, blue: 1), Color(red: 0.24, green: 0.56, blue: 1)], startPoint: .top, endPoint: .bottom))
                .frame(height: 244)
                .overlay(alignment: .bottom) {
                    HStack(spacing: 28) { ForEach(0..<4) { _ in Capsule().fill(Color(red: 0.03, green: 0.09, blue: 0.29)).frame(height: 28) } }.padding(.horizontal, 46).padding(.bottom, 40)
                }
                .shadow(color: Color(red: 0.3, green: 0.65, blue: 1).opacity(0.8), radius: 54)
            VStack(spacing: 40) {
                ForEach(0..<2) { row in
                    HStack(spacing: 50) {
                        ForEach(0..<3) { column in
                            let lit = row == 0 && column == 2
                            RoundedRectangle(cornerRadius: 46, style: .continuous)
                                .fill(lit ? AnyShapeStyle(LinearGradient(colors: [Color(red: 0.45, green: 0.74, blue: 1), Color(red: 0.12, green: 0.45, blue: 1)], startPoint: .top, endPoint: .bottom))
                                          : AnyShapeStyle(LinearGradient(colors: [.white.opacity(0.26), .white.opacity(0.10)], startPoint: .top, endPoint: .bottom)))
                                .overlay(RoundedRectangle(cornerRadius: 46, style: .continuous).strokeBorder(LinearGradient(colors: [.white.opacity(0.6), .white.opacity(0.04)], startPoint: .top, endPoint: .bottom), lineWidth: 3))
                                .frame(width: 148, height: 118)
                        }
                    }
                }
            }
        }
        .padding(98).frame(width: 824, height: 824)
        .background(shape.fill(LinearGradient(colors: [Color(white: 0.32), Color(white: 0.09)], startPoint: .top, endPoint: .bottom)))
        .overlay(shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.55), .white.opacity(0.05)], startPoint: .top, endPoint: .bottom), lineWidth: 4))
        .shadow(color: .black.opacity(0.35), radius: 24, y: 14)
        .frame(width: 1024, height: 1024)
    }
}

MainActor.assumeIsolated {
    let image = ImageRenderer(content: Icon()).cgImage!
    try! NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!.write(to: URL(filePath: CommandLine.arguments[1]))
}
