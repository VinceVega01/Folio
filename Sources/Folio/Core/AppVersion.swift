import Foundation

/// Single source of truth for Folio's application version and build number.
/// `scripts/build_app.sh` and GitHub Actions workflows read these exact constants directly.
public enum AppVersion {
    public static let current = "1.7.3"
    public static let buildNumber = "10703"
}
