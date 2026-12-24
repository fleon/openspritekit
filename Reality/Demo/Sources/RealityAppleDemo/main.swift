#if os(iOS)
import RealityDemo
import SpriteKitShim
import UIKit

@available(iOS 26.0, macCatalyst 26.0, *)
final class DemoViewController: UIViewController {
    private let game = SKView()

    override func loadView() { view = game }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let size = game.bounds.size
        guard size.width > 0, game.scene?.size != size else { return }
        let scene = RealityDemo.makeScene(for: game, size: size, title: "3D under SpriteKit", subtitle: "Apple's RealityKit and SpriteKit")
        scene.scaleMode = .aspectFill
        game.presentScene(scene)
    }

    override var prefersStatusBarHidden: Bool { true }
}

@available(iOS 26.0, macCatalyst 26.0, *)
final class DemoSceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: scene)
        window.rootViewController = DemoViewController()
        window.makeKeyAndVisible()
        self.window = window
    }
}

@available(iOS 26.0, macCatalyst 26.0, *)
final class DemoAppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession, options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: session.role)
        configuration.delegateClass = DemoSceneDelegate.self
        return configuration
    }
}

if #available(iOS 26.0, macCatalyst 26.0, *) {
    UIApplicationMain(CommandLine.argc, CommandLine.unsafeArgv, nil, NSStringFromClass(DemoAppDelegate.self))
}
#endif
