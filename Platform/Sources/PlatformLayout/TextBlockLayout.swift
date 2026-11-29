import Foundation
#if SPRITEKIT_SHIM
import SpriteKitShim
#else
import SpriteKit
import UIKit
#endif
import PlatformSprite

#if canImport(UIKit) || !canImport(Darwin)
/// A text block asks for its measured lines and stands by its alignment,
/// from its top or its first baseline.
extension TextBlockNode: LayoutSized {
    public var layoutSize: CGSize { sz(width, height) }

    public var layoutAnchor: CGPoint? {
        let x: CGFloat = switch lines.first?.horizontalAlignmentMode {
        case .left: 0
        case .right: 1
        default: 0.5
        }
        return pt(x, height > 0 ? (height - topAboveOrigin) / height : 1)
    }
}
#endif
