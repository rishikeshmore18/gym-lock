import UIKit

/// Keeps iPhone upright during the onboarding, and lets it turn everywhere
/// else. iPad always turns; the pages scale to fit either way.
final class OrientationDelegate: NSObject, UIApplicationDelegate {
    static var isPortraitOnly = true {
        didSet {
            guard oldValue != isPortraitOnly else { return }
            for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
                scene.keyWindow?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
            }
        }
    }

    func application(
        _ application: UIApplication,
        supportedInterfaceOrientationsFor window: UIWindow?
    ) -> UIInterfaceOrientationMask {
        guard UIDevice.current.userInterfaceIdiom == .phone else { return .all }
        return Self.isPortraitOnly ? .portrait : .allButUpsideDown
    }
}
