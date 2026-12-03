import SceneKit
import UIKit

/// The 3D viewer's SceneKit scene: the card slab with physically based materials, an image-based
/// environment drawn in code (a dim room with two soft boxes), a key light casting a soft shadow
/// onto an invisible wall behind the card, and a camera framing it.
@MainActor
enum CardViewerScene {
    struct Built {
        let scene: SCNScene
        /// Turned by the gestures and the parallax.
        let card: SCNNode
        /// Scaled by the pinch.
        let holder: SCNNode
        let camera: SCNNode
    }

    static func make(front: UIImage, back: UIImage, grade: CardGrade) -> Built {
        let scene = SCNScene()
        scene.lightingEnvironment.contents = environment
        scene.lightingEnvironment.intensity = 1.2

        let holder = SCNNode()
        scene.rootNode.addChildNode(holder)
        let card = SCNNode(geometry: geometry(front: front, back: back, grade: grade))
        card.castsShadow = true
        holder.addChildNode(card)

        let wall = SCNNode(geometry: SCNPlane(width: 12, height: 12))
        let shadowOnly = SCNMaterial()
        shadowOnly.lightingModel = .shadowOnly
        wall.geometry?.firstMaterial = shadowOnly
        wall.position = SCNVector3(0, 0, -0.55)
        wall.castsShadow = false
        scene.rootNode.addChildNode(wall)

        scene.rootNode.addChildNode(keyLight())

        let camera = SCNNode()
        camera.camera = {
            let camera = SCNCamera()
            camera.fieldOfView = CGFloat(CardViewerLayout.fieldOfView)
            camera.projectionDirection = .vertical
            camera.zNear = 0.1
            camera.zFar = 20
            camera.wantsHDR = false
            return camera
        }()
        camera.position = SCNVector3(0, 0, CardViewerLayout.cameraDistance(aspect: 9.0 / 19.5))
        scene.rootNode.addChildNode(camera)
        return Built(scene: scene, card: card, holder: holder, camera: camera)
    }

    /// From the upper left, in front: the shadow falls down and to the right, onto the wall.
    private static func keyLight() -> SCNNode {
        let light = SCNLight()
        light.type = .directional
        light.intensity = 650
        light.color = UIColor(white: 1, alpha: 1)
        light.castsShadow = true
        light.shadowMode = .deferred
        light.shadowColor = UIColor(white: 0, alpha: 0.5)
        light.shadowRadius = 14
        light.shadowSampleCount = 16
        light.shadowMapSize = CGSize(width: 1024, height: 1024)
        light.orthographicScale = 2.4
        light.zNear = 0.1
        light.zFar = 10
        let node = SCNNode()
        node.light = light
        node.position = SCNVector3(-1.2, 1.8, 3)
        node.look(at: SCNVector3(0, 0, 0))
        return node
    }

    // MARK: The card

    private static func geometry(front: UIImage, back: UIImage, grade: CardGrade) -> SCNGeometry {
        let slab = CardSlab.make()
        let parts = [slab.front, slab.back, slab.edge]
        var vertices: [CardSlab.Vertex] = []
        var elements: [SCNGeometryElement] = []
        for part in parts {
            let offset = UInt16(vertices.count)
            vertices += part.vertices
            elements.append(SCNGeometryElement(indices: part.indices.map { $0 + offset }, primitiveType: .triangles))
        }
        let geometry = SCNGeometry(
            sources: [
                SCNGeometrySource(vertices: vertices.map { SCNVector3($0.position) }),
                SCNGeometrySource(normals: vertices.map { SCNVector3($0.normal) }),
                SCNGeometrySource(textureCoordinates: vertices.map {
                    CGPoint(x: CGFloat($0.uv.x), y: CGFloat($0.uv.y))
                }),
            ],
            elements: elements
        )
        let finish = CardFinish.of(grade)
        geometry.materials = [
            face(front, finish: finish, foil: true),
            face(back, finish: finish, foil: false),
            edge(grade),
        ]
        return geometry
    }

    private static func face(_ image: UIImage, finish: CardFinish, foil: Bool) -> SCNMaterial {
        let material = SCNMaterial()
        material.lightingModel = .physicallyBased
        material.diffuse.contents = image
        material.diffuse.mipFilter = .linear
        material.diffuse.maxAnisotropy = 8
        material.diffuse.wrapS = .clamp
        material.diffuse.wrapT = .clamp
        material.metalness.contents = 0.0
        material.roughness.contents = foil ? finish.roughness : 0.5
        material.clearCoat.contents = foil ? finish.clearCoat : 0.12
        material.clearCoatRoughness.contents = 0.22
        material.isDoubleSided = false
        material.shaderModifiers = [.surface: CardViewerShader.surface]
        CardViewerShader.apply(foil ? finish : finish.backOnly, to: material)
        return material
    }

    /// The edge: the rank's colour, a little metallic, like a gilded card stock edge.
    private static func edge(_ grade: CardGrade) -> SCNMaterial {
        let material = SCNMaterial()
        material.lightingModel = .physicallyBased
        let rgba = CardColor.rgba(grade.rankHex) ?? [0.6, 0.6, 0.6, 1]
        material.diffuse.contents = UIColor(
            red: rgba[0] * 0.7,
            green: rgba[1] * 0.7,
            blue: rgba[2] * 0.7,
            alpha: 1
        )
        material.metalness.contents = 0.55
        material.roughness.contents = 0.38
        return material
    }

    // MARK: Environment

    /// An equirectangular room (1024 × 512): a dark gradient, two soft boxes up front and a warm
    /// strip low down, so glossy surfaces show moving highlights. Drawn once.
    static let environment: UIImage = {
        let size = CGSize(width: 1024, height: 512)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            let ctx = context.cgContext
            let space = CGColorSpaceCreateDeviceRGB()
            let wall = CGGradient(
                colorsSpace: space,
                colors: [
                    UIColor(white: 0.32, alpha: 1).cgColor,
                    UIColor(white: 0.12, alpha: 1).cgColor,
                    UIColor(white: 0.05, alpha: 1).cgColor,
                ] as CFArray,
                locations: [0, 0.55, 1]
            )
            if let wall {
                ctx.drawLinearGradient(wall, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
            }
            // The camera looks down −z, the panorama's centre (u = 0.5 at x = 512) faces it.
            softBox(ctx, centre: CGPoint(x: 400, y: 150), size: CGSize(width: 150, height: 90), white: 1)
            softBox(ctx, centre: CGPoint(x: 680, y: 190), size: CGSize(width: 110, height: 70), white: 0.75)
            softBox(ctx, centre: CGPoint(x: 512, y: 70), size: CGSize(width: 360, height: 40), white: 0.55)
            let warm = UIColor(red: 1, green: 0.82, blue: 0.62, alpha: 0.35)
            ctx.setFillColor(warm.cgColor)
            ctx.fill(CGRect(x: 0, y: 380, width: size.width, height: 22))
        }
    }()

    private static func softBox(_ ctx: CGContext, centre: CGPoint, size: CGSize, white: CGFloat) {
        let space = CGColorSpaceCreateDeviceRGB()
        guard let glow = CGGradient(
            colorsSpace: space,
            colors: [UIColor(white: white, alpha: 1).cgColor, UIColor(white: white, alpha: 0).cgColor] as CFArray,
            locations: [0.35, 1]
        ) else { return }
        ctx.saveGState()
        ctx.translateBy(x: centre.x, y: centre.y)
        ctx.scaleBy(x: size.width / size.height, y: 1)
        ctx.drawRadialGradient(
            glow,
            startCenter: .zero,
            startRadius: 0,
            endCenter: .zero,
            endRadius: size.height,
            options: []
        )
        ctx.restoreGState()
    }
}

/// The card face's light response, a SceneKit surface shader modifier (Metal): a soft glare
/// where the face mirrors the key light, a fresnel sheen at grazing angles, a foil overlay whose
/// colours slide with the angle and sparkles that wink when their facet catches the light. It only
/// changes the face's own pixels, so nothing ever draws outside the card.
enum CardViewerShader {
    static let surface = """
    #pragma arguments
    float glare;
    float foil;
    float sparkle;
    float prism;
    float3 glareTint;
    float3 sparkleTint;
    float3 foilA;
    float3 foilB;
    float3 foilC;
    #pragma body
    float3 n = normalize(_surface.normal);
    float3 v = normalize(_surface.view);
    float3 l = normalize(float3(-0.4, 0.6, 1.0));
    float3 h = normalize(l + v);
    float ndh = saturate(dot(n, h));
    float ndv = saturate(dot(n, v));
    float2 uv = _surface.diffuseTexcoord;
    // Lobes on the mirror angle: zero while the card faces you square on (the light sits off
    // to the upper left), rising only as it's turned to mirror the light, so the art is never
    // veiled at rest.
    float broad = pow(ndh, 16.0);
    float tight = pow(ndh, 140.0);
    float fresnel = pow(1.0 - ndv, 5.0);
    float3 base = _surface.diffuse.rgb;
    if (foil > 0.0) {
        float phase = (uv.x * 0.8 + uv.y * 1.1) + (n.x * 1.6 - n.y * 1.3);
        float t = fract(phase) * 3.0;
        float3 tint = t < 1.0 ? mix(foilA, foilB, t)
            : (t < 2.0 ? mix(foilB, foilC, t - 1.0) : mix(foilC, foilA, t - 2.0));
        if (prism > 0.5) {
            tint = 0.5 + 0.5 * cos(6.2831 * (fract(phase) + float3(0.0, 0.33, 0.67)));
        }
        float3 low = 2.0 * base * tint;
        float3 high = 1.0 - 2.0 * (1.0 - base) * (1.0 - tint);
        float3 overlay = mix(low, high, step(0.5, base));
        _surface.diffuse.rgb = mix(base, overlay, foil * (0.12 + 0.88 * broad));
    }
    float3 light = glareTint * glare * (0.25 * broad * broad + 0.9 * tight + 0.35 * fresnel);
    if (sparkle > 0.0) {
        float2 grid = uv * float2(46.0, 64.4);
        float2 cell = floor(grid);
        float seed = fract(sin(dot(cell, float2(12.9898, 78.233))) * 43758.5453);
        float facet = fract(seed * 7.13 + n.x * 2.3 + n.y * 1.7);
        float wink = smoothstep(0.06, 0.0, abs(facet - 0.5)) * step(0.88, seed);
        float dotShape = smoothstep(0.4, 0.0, length(fract(grid) - 0.5));
        light += sparkleTint * sparkle * wink * dotShape * (0.4 + 0.6 * broad);
    }
    _surface.emission.rgb += min(light, float3(0.45));
    """

    @MainActor
    static func apply(_ finish: CardFinish, to material: SCNMaterial) {
        let colors = finish.foilColors + Array(
            repeating: SIMD3<Float>(1, 1, 1),
            count: max(0, 3 - finish.foilColors.count)
        )
        material.setValue(NSNumber(value: finish.glare), forKey: "glare")
        material.setValue(NSNumber(value: finish.foilColors.isEmpty && !finish.prism ? 0 : finish.foil), forKey: "foil")
        material.setValue(NSNumber(value: finish.sparkle), forKey: "sparkle")
        material.setValue(NSNumber(value: finish.prism ? 1 : 0), forKey: "prism")
        material.setValue(NSValue(scnVector3: SCNVector3(finish.glareTint)), forKey: "glareTint")
        material.setValue(NSValue(scnVector3: SCNVector3(finish.sparkleTint)), forKey: "sparkleTint")
        material.setValue(NSValue(scnVector3: SCNVector3(colors[0])), forKey: "foilA")
        material.setValue(NSValue(scnVector3: SCNVector3(colors[1])), forKey: "foilB")
        material.setValue(NSValue(scnVector3: SCNVector3(colors[2])), forKey: "foilC")
    }
}

extension CardFinish {
    /// The back: the same glare (it's the same glossy stock), no foil or sparkles.
    var backOnly: CardFinish {
        var finish = self
        finish.foil = 0
        finish.sparkle = 0
        finish.glare = max(glare * 0.6, 0.06)
        return finish
    }
}
