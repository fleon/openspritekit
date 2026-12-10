import Foundation
import SpriteKitShim

/// Shapes, a crop with a shape mask, a GLSL shader, text and an action:
/// a little of each thing the renderer draws, under the shell's own title.
final class DemoScene: SKScene {
    override func didMove(to view: SKView) {
        backgroundColor = UIColor(red: 0.10, green: 0.12, blue: 0.20, alpha: 1)
        anchorPoint = CGPoint(x: 0.5, y: 0.5)

        let title = SKLabelNode(fontNamed: "Montserrat-Bold")
        title.text = DemoController.title
        title.fontSize = 56
        title.fontColor = .white
        title.position = CGPoint(x: 0, y: size.height * 0.32)
        addChild(title)

        let subtitle = SKLabelNode(fontNamed: "Montserrat-Medium")
        subtitle.text = DemoController.subtitle
        subtitle.fontSize = 24
        subtitle.fontColor = UIColor(white: 1, alpha: 0.7)
        subtitle.position = CGPoint(x: 0, y: size.height * 0.32 - 44)
        addChild(subtitle)

        // Rounded cards with a stroke, in a row.
        let colours: [UIColor] = [
            UIColor(red: 0.95, green: 0.36, blue: 0.36, alpha: 1),
            UIColor(red: 0.98, green: 0.75, blue: 0.25, alpha: 1),
            UIColor(red: 0.35, green: 0.80, blue: 0.50, alpha: 1),
            UIColor(red: 0.35, green: 0.60, blue: 0.95, alpha: 1),
        ]
        for (index, colour) in colours.enumerated() {
            let card = SKShapeNode(rectOf: CGSize(width: 120, height: 120), cornerRadius: 24)
            card.fillColor = colour
            card.strokeColor = .white
            card.lineWidth = 4
            card.position = CGPoint(x: CGFloat(index) * 150 - 225, y: 40)
            addChild(card)
        }

        // A spinning star: a path, an action.
        let star = SKShapeNode(path: Self.star(points: 5, outer: 70, inner: 30))
        star.fillColor = UIColor(red: 1, green: 0.85, blue: 0.3, alpha: 1)
        star.strokeColor = .clear
        star.position = CGPoint(x: -260, y: -170)
        star.run(.repeatForever(.rotate(byAngle: .pi * 2, duration: 4)))
        addChild(star)

        // Stripes cropped to a circle.
        let crop = SKCropNode()
        let mask = SKShapeNode(circleOfRadius: 80)
        mask.fillColor = .white
        crop.maskNode = mask
        for stripe in 0..<8 {
            let bar = SKSpriteNode(color: stripe.isMultiple(of: 2) ? .white : UIColor(red: 0.95, green: 0.36, blue: 0.36, alpha: 1),
                                   size: CGSize(width: 20, height: 200))
            bar.position = CGPoint(x: CGFloat(stripe) * 20 - 70, y: 0)
            crop.addChild(bar)
        }
        crop.position = CGPoint(x: 0, y: -170)
        addChild(crop)

        // A sprite with a GLSL shader, as SpriteKit takes it.
        let shaded = SKSpriteNode(color: .white, size: CGSize(width: 160, height: 160))
        shaded.shader = SKShader(source: """
        void main() {
            vec2 uv = v_tex_coord;
            float wave = 0.5 + 0.5 * sin(u_time * 2.0 + uv.x * 6.2832);
            gl_FragColor = vec4(uv.x, uv.y, wave, 1.0);
        }
        """)
        shaded.position = CGPoint(x: 260, y: -170)
        addChild(shaded)
    }

    /// A ring where each touch lands: the shell's pointer, as a touch.
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            let ring = SKShapeNode(circleOfRadius: 36)
            ring.strokeColor = .white
            ring.lineWidth = 6
            ring.fillColor = .clear
            ring.position = touch.location(in: self)
            addChild(ring)
        }
    }

    private static func star(points: Int, outer: CGFloat, inner: CGFloat) -> CGPath {
        let path = CGMutablePath()
        for index in 0..<(points * 2) {
            let radius = index.isMultiple(of: 2) ? outer : inner
            let angle = CGFloat(index) * .pi / CGFloat(points) - .pi / 2
            let point = CGPoint(x: cos(angle) * radius, y: sin(angle) * radius)
            if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        path.closeSubpath()
        return path
    }
}
