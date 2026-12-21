import AppKit
import SceneKit
import simd

/// The original mesh is generated locally from the supplied turnaround.
/// Only the face's albedo is projected from the reference. No image planes
/// stand in for the head, hair, robe, sleeves, or hands.
final class QingheAvatar: NSView {
    static let size = NSSize(width: 194, height: 286)
    private let view = SCNView(frame: .zero, options: [SCNView.Option.preferredRenderingAPI.rawValue: SCNRenderingAPI.metal.rawValue])
    private let rig = QingheRig()
    private var sampledTime = -1.0
    private(set) var dancing = false
    var poseSignature: [CGFloat] { rig.signature }
    var displayedReadout: [String] { rig.readout }
    override init(frame: NSRect) {
        super.init(frame: frame)
        view.frame = bounds
        view.autoresizingMask = [.width, .height]
        view.scene = rig.scene
        view.pointOfView = rig.camera
        view.backgroundColor = .clear
        view.wantsLayer = true
        view.layer?.isOpaque = false
        view.antialiasingMode = .multisampling4X
        view.autoenablesDefaultLighting = false
        view.rendersContinuously = false
        view.isPlaying = false
        view.setAccessibilityElement(false)
        addSubview(view)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    func update(label: String, period: String, dancing next: Bool) {
        if rig.setReadout(label: label, period: period) { view.needsDisplay = true }
        if dancing != next {
            dancing = next
            sampledTime = -1
            rig.pose(time: next ? 0 : nil)
            view.needsDisplay = true
        }
    }
    func animate(_ time: TimeInterval) {
        guard dancing, sampledTime < 0 || time - sampledTime >= 1.0 / 30 else { return }
        sampledTime = time
        rig.pose(time: time)
        view.needsDisplay = true
    }
    func snapshot() -> NSImage { view.snapshot() }
}

private final class QingheRig {
    let scene = SCNScene()
    let camera = SCNNode()
    private let body = SCNNode(), top = SCNNode(), head = SCNNode(), skirt = SCNNode(), hair = SCNNode()
    private let right = SCNNode(), left = SCNNode()
    private let badge = SCNMaterial()
    private(set) var readout = [String]()
    var signature: [CGFloat] { [body.position.x, top.eulerAngles.z, head.eulerAngles.y, left.eulerAngles.z, right.eulerAngles.x, hair.eulerAngles.x, skirt.eulerAngles.y] }

    init() {
        let cameraConfig = SCNCamera()
        cameraConfig.usesOrthographicProjection = true
        cameraConfig.orthographicScale = 1.10
        cameraConfig.zNear = 0.1; cameraConfig.zFar = 12
        camera.camera = cameraConfig
        camera.position = SCNVector3(0, 1.14, 4.4)
        camera.look(at: SCNVector3(0, 1.0, 0))
        scene.rootNode.addChildNode(camera)
        scene.background.contents = NSColor.clear
        lighting(.ambient, NSColor(srgbRed: 0.87, green: 0.91, blue: 1, alpha: 1), 415, SCNVector3Zero)
        lighting(.directional, NSColor(srgbRed: 1, green: 0.93, blue: 0.83, alpha: 1), 890, SCNVector3(-1.8, 3, 3))
        lighting(.directional, NSColor(srgbRed: 0.80, green: 0.88, blue: 1, alpha: 1), 460, SCNVector3(2.2, 1.5, -2.5))
        scene.rootNode.addChildNode(body)
        body.addChildNode(top); body.addChildNode(skirt)
        top.position.y = 1.01
        skirt.position.y = 1.01
        let robe=photoMaterial("Bodice",0xe7d7c8), skirtSilk=photoMaterial("Skirt",0xe7d7c8)
        let scarf=material(0xe8dcd0), lining=material(0xd3bdac)
        let trim=material(0xf0e5dc), skin=material(0xd2ab92)
        let darkHair=material(0x241c19,shine:0.12), hairSilk=photoMaterial("Hair",0x261b13)
        let metallic=material(0xc8c6bf,shine:0.82), pearl=material(0xfcf2d9,shine:0.58)

        // Project the silhouette through the three photographed dress views.
        // Torso and skirt share a waist and fabric instead of stacking cones.
        skirt.addChildNode(shell(rows:46,segments:112,material:skirtSilk){ u,v in
            let a=u*2 * .pi
            let flare=pow(v,0.81)
            let valleys=0.009*sin(23*a+v*1.4)+0.005*sin(11*a-v*2.2)
            let r=0.118+flare*0.212+valleys*v
            let depth=0.082+flare*0.160+valleys*v
            let hem=0.008*v*v*sin(7*a)+0.004*v*v*cos(17*a)
            return SIMD3(r*sin(a),0.023-0.973*v+hem,depth*cos(a)-0.012)
        })
        // Narrow inner hem and shoes remain real elements for the profile.
        skirt.addChildNode(shell(rows:6,segments:88,material:lining){ u,v in
            let a=u*2 * .pi
            return SIMD3((0.300+0.004*sin(13*a))*sin(a),-0.931-0.038*v+0.006*sin(7*a),0.225*cos(a)-0.008)
        })
        for sign in [-Float(1),1] {
            let shoe=oval(0.043,0.023,0.074,scarf)
            shoe.position=SCNVector3(sign*0.050,0.026,0.043)
            body.addChildNode(shoe)
        }
        top.addChildNode(shell(rows:35,segments:79,material:robe){ u,v in
            let a=u*2 * .pi
            let shoulder=pow(min(1,v/0.18),0.57)
            let r=(0.124+0.054*sin(v * .pi)+0.018*sin(2 * .pi*v))*shoulder
            let depth=0.072+0.025*sin(v * .pi)
            let seam=0.004*sin(14*a+v*3)*sin(v * .pi)
            return SIMD3((r+seam)*sin(a),0.486-0.472*v,depth*cos(a)+0.009*sin(v * .pi))
        })
        // Skin tone is matched to the photographed chin. Taper into the
        // neckline instead of leaving an isolated dark cylinder.
        let neckTone = photoMaterial("Neck",0xcda38b)
        top.addChildNode(shell(rows:20,segments:50,material:neckTone){u,v in
            let a=u*2 * .pi
            let r=0.043+0.022*pow(v,3)
            return SIMD3(r*sin(a),0.536-0.082*v,0.014+(0.037+0.010*v)*cos(a))
        })
        for j in 0..<2 {
            let tail=material(0xe4d6c9)
            let strip=shell(rows:27,segments:7,material:tail){ u,v in
                let f=Float(j)
                return SIMD3(0.024+f*0.035+(u-0.5)*0.026+sin(v*3.5+f)*0.018*v,
                             0.037-v*(0.46+f*0.11),0.098+0.098*v+0.008*cos(u*5+v*4))
            }
            top.addChildNode(strip)
        }
        for (s,joint) in [(-Float(1),left),(Float(1),right)] {
            let cloth=photoMaterial(s<0 ? "SleeveLeft" : "SleeveRight",0xe5d5c5)
            joint.position=SCNVector3(s*0.117,0.433,0.004)
            top.addChildNode(joint)
            joint.addChildNode(shell(rows:41,segments:64,material:cloth){ u,v in
                let a=u*2 * .pi
                let rounded=pow(min(1,(v+0.07)/0.17),0.69)
                let r=(0.062+0.025*v+0.004*sin(a*8+v*3))*rounded
                let drape=pow(v,2.2)*(0.146*(1+s*sin(a))*0.5+0.048*max(0,-cos(a)))
                return SIMD3(s*(0.082*v)+r*sin(a),-0.405*v-drape, (r*0.78)*cos(a)+0.028*v)
            })
            let palm=oval(0.022,0.045,0.016,skin)
            palm.position=SCNVector3(s*0.092,-0.425,0.066)
            joint.addChildNode(palm)
            for f in 0..<4 {
                let finger=oval(0.0055,0.018-Float(abs(f-1))*0.002,0.006,skin)
                finger.position=SCNVector3(s*0.092+(Float(f)-1.5)*0.009,-0.462,0.070)
                finger.eulerAngles.z=(CGFloat(f)-1.5)*0.055
                joint.addChildNode(finger)
            }
        }
        head.position = SCNVector3(0,0.515,0.028)
        top.addChildNode(head)
        let face = material(0xc2977e)
        let textureURL = Bundle.main.url(forResource: "Face", withExtension: "png", subdirectory: "Qinghe")
        if let textureURL, let image = NSImage(contentsOf: textureURL) {
            face.diffuse.contents = image
            face.diffuse.magnificationFilter = .linear; face.diffuse.minificationFilter = .linear
            face.lightingModel = .constant
        }
        head.addChildNode(shell(rows: 54, segments: 88, material: face) { u,v in
            let a = (u-0.5)*2 * .pi
            let breadth = pow(max(0.0001,sin(.pi*(0.09+v*0.89))), 0.46)
            let jaw = 1-0.075*smooth((v-0.60)/0.35)
            let front = pow(max(0,cos(a)),4)
            let x = 0.116*breadth*jaw*sin(a)
            let depth = 0.066*breadth*cos(a)
            let tip = 0.026*exp(-pow((v-0.68)/0.05,2)-pow(a/0.19,2))
            let bridge = 0.013*exp(-pow((v-0.58)/0.14,2)-pow(a/0.16,2))
            let lips = 0.008*exp(-pow((v-0.81)/0.054,2)-pow(a/0.31,2))
            return SIMD3(x,0.318*(1-v),depth+front*(0.009+tip+bridge+lips))
        })
        // One continuous cap with an asymmetric sweep and a single full
        // hair mantle. The fall uses the actual rear photo, not black rods.
        head.addChildNode(shell(rows:39,segments:102,material:darkHair){ u,v in
            let a=(u-0.5)*2 * .pi
            let part=exp(-pow(a/0.15,2))*0.015
            let edge=0.294+part-0.180*pow(abs(sin(a/2)),1.14)
            let y=0.349-(0.349-edge)*v
            let r=pow(sin(v*1.51),0.64)*(1+0.012*sin(a*29+v*5))
            return SIMD3(0.127*r*sin(a),y,0.102*r*cos(a)-0.015)
        })
        let bun=shell(rows:26,segments:64,material:darkHair){ u,v in
            let a=u*2 * .pi,d=v * .pi
            let r=sin(d)*(1+0.027*cos(a*12+v*4))
            return SIMD3(0.071*r*sin(a),0.044*cos(d),0.070*r*cos(a))
        }
        bun.position=SCNVector3(0.002,0.337,-0.066);bun.eulerAngles.x=0.19;head.addChildNode(bun)
        hair.position=SCNVector3(0,0.245,-0.066)
        head.addChildNode(hair)
        hair.addChildNode(shell(rows:43,segments:82,material:hairSilk){ u,v in
            let a=u*2 * .pi
            let taper=1-0.97*pow(v,1.6)
            let crown=0.43+0.57*smooth(v/0.19)
            let r=(0.116+0.008*sin(17*a+v*4))*taper*crown
            let fall=0.90-0.12*abs(sin(a))-0.10*max(0,cos(a))
            return SIMD3(r*sin(a)+0.016*sin(v*5)*v,-fall*v,-0.072-0.081*sin(v*1.65)+0.035*cos(a)*taper)
        })
        for sign in [-Float(1),1] {
            let ear=oval(0.014,0.029,0.010,skin)
            ear.position=SCNVector3(sign*0.110,0.145,-0.007);head.addChildNode(ear)
            let chain=SCNNode(geometry:SCNCylinder(radius:0.0015,height:0.066))
            chain.geometry?.firstMaterial=metallic;chain.position=SCNVector3(sign*0.113,0.086,0.011);head.addChildNode(chain)
            let drop=oval(0.0046,0.0075,0.0042,pearl)
            drop.position=SCNVector3(sign*0.113,0.050,0.011);head.addChildNode(drop)
            for j in 0..<4 {
                let f=Float(j)
                let temple=shell(rows:24,segments:6,material:darkHair){ u,v in
                    let a=u*2 * .pi,r=(0.0028-f*0.00015)*(1-0.92*v)
                    return SIMD3(sign*(0.088+f*0.004+0.030*sin(v*2.6))+r*sin(a),0.263-0.164*v-f*0.007,
                                 0.047+0.017*sin(v*3)+r*cos(a))
                }
                head.addChildNode(temple)
            }
        }
        for index in 0..<5 {
            let flower=oval(0.008,0.008,0.006,pearl), a=Float(index)*2 * .pi/5
            flower.position=SCNVector3(-0.012+cos(a)*0.009,0.271+sin(a)*0.009,-0.150);head.addChildNode(flower)
        }
        for side in [-Float(1),1] {
            hair.addChildNode(shell(rows:26,segments:7,material:trim){ u,v in
                SIMD3(-0.012+side*(0.006+0.012*v)+(u-0.5)*0.011,0.026-0.64*v,-0.121-0.069*sin(v*1.60)+0.004*cos(u*4+v*11))
            })
        }
        // A lightweight jade/ink readout woven onto the chest, parented to the
        // same torso joint so it follows both sway and turn.
        badge.lightingModel = .constant
        badge.isDoubleSided = true
        badge.diffuse.minificationFilter = .linear
        badge.diffuse.magnificationFilter = .linear
        let badgeGeometry = SCNPlane(width: 0.199, height: 0.119)
        badgeGeometry.materials = [badge]
        let badgeNode=SCNNode(geometry:badgeGeometry)
        badgeNode.position=SCNVector3(0,0.219,0.155)
        top.addChildNode(badgeNode)
        pose(time:nil)
    }

    func setReadout(label: String, period: String) -> Bool {
        let number = label.allSatisfy(\.isNumber) && !label.isEmpty ? label + "%" : label
        let displayPeriod = period.lowercased() == "week" ? "WEEK" : period
        let value = [number,displayPeriod]
        guard readout != value else { return false }
        readout = value
        let image=NSImage(size:NSSize(width:384,height:234),flipped:false) { rect in
            let tile=NSBezierPath(roundedRect:rect.insetBy(dx:8,dy:8),xRadius:49,yRadius:49)
            NSColor(srgbRed:0.065,green:0.15,blue:0.123,alpha:0.95).setFill(); tile.fill()
            NSColor(srgbRed:0.83,green:0.76,blue:0.58,alpha:1).setStroke(); tile.lineWidth=6; tile.stroke()
            let warm=NSColor(srgbRed:0.99,green:0.96,blue:0.86,alpha:1)
            func centered(_ value:String,_ y:CGFloat,_ size:CGFloat,_ weight:NSFont.Weight,_ color:NSColor){
                let text=NSAttributedString(string:value,attributes:[.font:NSFont.monospacedDigitSystemFont(ofSize:size,weight:weight),.foregroundColor:color])
                text.draw(at:NSPoint(x:(rect.width-text.size().width)/2,y:y))
            }
            centered(number,86,103,.semibold,warm)
            centered(displayPeriod,29,42,.medium,NSColor(srgbRed:0.74,green:0.88,blue:0.79,alpha:1))
            return true
        }
        badge.diffuse.contents = image
        return true
    }

    func pose(time: TimeInterval?) {
        let t = Float(time ?? 0)*1.32
        let active: Float = time == nil ? 0 : min(1,Float((time ?? 0)*2))
        let sway = sin(t)*active
        let lift = sin(2*t+0.28)*active
        SCNTransaction.begin()
        SCNTransaction.animationDuration = 0
        SCNTransaction.disableActions = true
        body.position=SCNVector3(0.048*sway,0.007*max(0,lift),0)
        body.eulerAngles=SCNVector3(0,-0.21+0.095*sway,0)
        top.eulerAngles=SCNVector3(0.023*lift,-0.075*sway,0.061*sway)
        head.eulerAngles=SCNVector3(0.012+0.028*lift,0.045+0.09*sway,-0.016-0.038*sway)
        left.eulerAngles=SCNVector3(-0.08*active+0.13*sway,0.06*lift,-0.04-0.09*active+0.10*sway)
        right.eulerAngles=SCNVector3(-0.07*active-0.12*sway,-0.06*lift,0.04+0.10*active+0.10*sway)
        hair.eulerAngles=SCNVector3(0.045*lift,0,-0.062*sin(t-0.43)*active)
        skirt.eulerAngles=SCNVector3(0.016*lift,0.092*sin(t-0.6)*active,0.027*sway)
        SCNTransaction.commit()
    }

    private func lighting(_ type:SCNLight.LightType,_ color:NSColor,_ intensity:CGFloat,_ point:SCNVector3){
        let light = SCNLight(); light.type=type; light.color=color; light.intensity=intensity
        let node=SCNNode(); node.light=light; node.position=point
        if type != .ambient { node.look(at:SCNVector3(0,1,0)) }
        scene.rootNode.addChildNode(node)
    }
}

private func smooth(_ f:Float) -> Float { let t=min(1,max(0,f)); return t*t*(3-2*t) }
private func material(_ hex:UInt32, shine:CGFloat=0.08) -> SCNMaterial {
    let m=SCNMaterial()
    m.lightingModel = .blinn
    m.diffuse.contents=NSColor(srgbRed:CGFloat((hex>>16)&255)/255,green:CGFloat((hex>>8)&255)/255,blue:CGFloat(hex&255)/255,alpha:1)
    m.specular.contents=NSColor(white:shine,alpha:1)
    m.shininess=0.25
    m.isDoubleSided=true
    return m
}
private func photoMaterial(_ name:String,_ fallback:UInt32) -> SCNMaterial {
    let m=material(fallback)
    if let url=Bundle.main.url(forResource:name,withExtension:"png",subdirectory:"Qinghe"),
       let image=NSImage(contentsOf:url) {
        m.diffuse.contents=image
        m.diffuse.magnificationFilter = .linear; m.diffuse.minificationFilter = .linear
        m.diffuse.intensity = 0.75
        m.emission.contents = image
        m.emission.intensity = 0.21
        m.lightingModel = .blinn
    }
    return m
}
private func oval(_ x:Float,_ y:Float,_ z:Float,_ material:SCNMaterial) -> SCNNode {
    let g=SCNSphere(radius:1); g.segmentCount=18; g.materials=[material]
    let n=SCNNode(geometry:g); n.scale=SCNVector3(x,y,z); return n
}
private func shell(rows:Int,segments:Int,material:SCNMaterial,point:(Float,Float)->SIMD3<Float>) -> SCNNode {
    var p=[SCNVector3](), normals=[SCNVector3](), uv=[CGPoint](), indices=[UInt16]()
    let du:Float=1/Float(segments),dv:Float=1/Float(rows)
    for j in 0...rows {
        let v=Float(j)*dv
        for i in 0...segments {
            let u=Float(i)*du
            let a=point(u,v)
            let along=point(min(1,u+du*0.4),v)-point(max(0,u-du*0.4),v)
            let down=point(u,min(1,v+dv*0.4))-point(u,max(0,v-dv*0.4))
            let cross=simd_cross(down,along)
            let n=simd_length_squared(cross)>1e-14 ? simd_normalize(cross):SIMD3<Float>(0,1,0)
            p.append(SCNVector3(a.x,a.y,a.z)); normals.append(SCNVector3(n.x,n.y,n.z))
            uv.append(CGPoint(x:CGFloat(u),y:CGFloat(v)))
            if j<rows && i<segments {
                let a=UInt16(j*(segments+1)+i), b=a+UInt16(segments+1)
                indices.append(contentsOf:[a,b,a+1,a+1,b,b+1])
            }
        }
    }
    let data=indices.withUnsafeBytes{Data($0)}
    let element=SCNGeometryElement(data:data,primitiveType:.triangles,primitiveCount:indices.count/3,bytesPerIndex:2)
    let geometry=SCNGeometry(sources:[SCNGeometrySource(vertices:p),SCNGeometrySource(normals:normals),SCNGeometrySource(textureCoordinates:uv)],elements:[element])
    geometry.firstMaterial=material
    return SCNNode(geometry:geometry)
}
