#if SPRITEKIT_SHIM
import ShellDemo
import SpriteKitShim

extension RealityDemo {
    /// Has the shells' demo controller show it. Before a shell starts.
    public static func install(subtitle: String, quit: @escaping @MainActor () -> Void) {
        DemoController.title = "3D under SpriteKit"
        DemoController.subtitle = subtitle
        DemoController.quit = quit
        DemoController.isShown = { isShown }
        DemoController.makeScene = { view, size in makeScene(for: view, size: size, title: DemoController.title, subtitle: DemoController.subtitle) }
    }
}
#endif
