import Foundation

/// The few values to change before shipping.
nonisolated enum AppConfig {
    /// Folder that holds newer copies of the JSON files in `Resources`. Leave nil to use the built-in ones.
    static let contentURL: URL? = nil

    static let yearlyID = "esticraft.pro.yearly"
    static let monthlyID = "esticraft.pro.monthly"
    static let subscriptionGroup = "21570001"

    static let termsURL = URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!
    /// Replace with your own address. The App Store requires one.
    static let privacyURL: URL? = nil
    static let supportEmail: String? = nil
}
