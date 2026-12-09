import Foundation

enum APIErrorMessageSanitizer {
    private static let maxLength = 500

    static func displayMessage(from data: Data) -> String {
        displayMessage(String(data: data, encoding: .utf8)) ?? L10n.Common.noResponseBody
    }

    static func displayMessage(_ rawMessage: String?) -> String? {
        guard let rawMessage else {
            return nil
        }

        let message = rawMessage
            .replacingOccurrences(of: #"<[^>]+>"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard !message.isEmpty else {
            return nil
        }

        if message.count <= maxLength {
            return message
        }

        return String(message.prefix(maxLength))
    }
}
