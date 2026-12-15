import Foundation

public enum DockStyle: String, Sendable, CaseIterable, Codable {
    case glass
    case snowLeopard

    public var title: String {
        switch self {
        case .glass: "Liquid Glass"
        case .snowLeopard: "Snow Leopard"
        }
    }
}
