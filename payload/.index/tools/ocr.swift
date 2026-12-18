// OCR für gescannte PDFs über Apple Vision (offline, Deutsch + Englisch, keine Zusatzpakete).
// Aufruf: ocr <datei.pdf>   -> Markdown mit Text je Seite auf stdout
import Foundation
import PDFKit
import Vision
import AppKit

guard CommandLine.arguments.count > 1,
      let doc = PDFDocument(url: URL(fileURLWithPath: CommandLine.arguments[1])) else {
    FileHandle.standardError.write("Usage: ocr <file.pdf>\n".data(using: .utf8)!)
    exit(1)
}

func render(_ page: PDFPage, scale: CGFloat) -> CGImage? {
    let box = page.bounds(for: .mediaBox)
    let w = Int(box.width * scale), h = Int(box.height * scale)
    guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpaceCreateDeviceRGB(),
                              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
    ctx.setFillColor(NSColor.white.cgColor)
    ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
    ctx.scaleBy(x: scale, y: scale)
    page.draw(with: .mediaBox, to: ctx)
    return ctx.makeImage()
}

for i in 0..<doc.pageCount {
    guard let page = doc.page(at: i), let img = render(page, scale: 3.0) else { continue }
    let req = VNRecognizeTextRequest()
    req.recognitionLevel = .accurate
    req.usesLanguageCorrection = true
    req.recognitionLanguages = ["de-DE", "en-US"]
    try? VNImageRequestHandler(cgImage: img, options: [:]).perform([req])
    // Zeilen von oben nach unten, innerhalb der Zeile von links nach rechts
    let obs = (req.results ?? []).sorted {
        let dy = $0.boundingBox.midY - $1.boundingBox.midY
        return abs(dy) > 0.008 ? dy > 0 : $0.boundingBox.minX < $1.boundingBox.minX
    }
    print("\n<!-- Seite \(i + 1) -->\n")
    for o in obs { if let t = o.topCandidates(1).first?.string { print(t) } }
}
