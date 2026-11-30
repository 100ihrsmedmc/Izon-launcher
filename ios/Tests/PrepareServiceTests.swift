import Foundation

/// Run with PrepareService.swift; no app, simulator or network is needed.
@main
struct PrepareServiceTests {
    static func main() {
        let cases: [(String, String?)] = [
            ("example.com:8098", "https://example.com:8098"),
            ("  https://example.com/  ", "https://example.com"),
            ("http://192.168.1.5:8098/", "http://192.168.1.5:8098"),
            ("https://a.example/horizon/", "https://a.example/horizon"),
            ("", nil),
            ("   ", nil),
            ("ftp://example.com", nil),
            ("/just/a/path", nil),
        ]
        for (typed, expected) in cases {
            let got = PrepareService.address(typed)?.absoluteString
            precondition(got == expected, "address(\(typed.debugDescription)) gave \(got ?? "nil"), wanted \(expected ?? "nil")")
        }
        print("prepare service address: all cases passed")
    }
}
