// Checks a PDF report: it must show days and hours only, never goals.
// swift check_pdf.swift report.pdf
import Foundation
import PDFKit

let path = CommandLine.arguments[1]
guard let doc = PDFDocument(url: URL(fileURLWithPath: path)) else { print("Cannot open \(path)"); exit(1) }
let text = (0..<doc.pageCount).compactMap { doc.page(at: $0)?.string }.joined(separator: "\n")
print("pages: \(doc.pageCount)")
print(text.prefix(1500))
let forbidden = ["goal", "Goal", "target", "Target", "left", "If you stop", "Weekly", "weekly", "Today", "יעד", "נשאר", "אם תפסיקו"]
let found = forbidden.filter { text.contains($0) }
if !found.isEmpty { print("FORBIDDEN WORDS IN REPORT: \(found)"); exit(1) }
let required = CommandLine.arguments.dropFirst(2)
for r in required where !text.contains(r) { print("MISSING: \(r)"); exit(1) }
print("PDF check OK")
