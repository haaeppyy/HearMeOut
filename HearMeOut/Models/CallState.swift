import Foundation

enum CallState: Equatable {
    case idle
    case connecting
    case ringing
    case reconnecting
    case connected
    case ended
    case failed(String)
}
