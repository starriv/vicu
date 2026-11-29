extension Error {
    var isAuthenticationFailure: Bool {
        if let serverError = self as? VicuServerError {
            return serverError.statusCode == 401 || serverError.statusCode == 403
        }
        if let brokerError = self as? BrokerError,
           case .oauthReconnectRequired = brokerError {
            return true
        }
        guard let apiError = self as? APIClientError,
              let statusCode = apiError.statusCode else {
            return false
        }

        return statusCode == 401 || statusCode == 403
    }
}
