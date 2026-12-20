/// Where macOS lets Thumbspan type.
///
/// Up to 27.2 the Accessibility permission is all or nothing. 27.3 can also allow typing into
/// chosen apps only, and then silently drops the keystrokes meant for any other.
public enum TypingAccess: Equatable, Sendable {
    case none, someApps, everywhere

    /// - Parameters:
    ///   - trusted: `AXIsProcessTrusted`. Notices changes while running, but says yes for chosen
    ///     apps too.
    ///   - unrestricted: `CGPreflightPostEventAccess`. Says no for chosen apps, but keeps its first
    ///     answer for the life of the process. Nil if it couldn't be asked.
    ///   - canBeLimited: whether this macOS has the choice at all. Without it `trusted` settles it.
    public init(trusted: Bool, unrestricted: Bool?, canBeLimited: Bool) {
        if !trusted {
            self = .none
        } else if canBeLimited, unrestricted == false {
            self = .someApps
        } else {
            self = .everywhere
        }
    }
}
