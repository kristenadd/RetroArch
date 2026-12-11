/*  RetroArch - A frontend for libretro.
 *
 *  RetroArch is free software: you can redistribute it and/or modify it under the terms
 *  of the GNU General Public License as published by the Free Software Found-
 *  ation, either version 3 of the License, or (at your option) any later version.
 *
 *  See the COPYING file at the root of the source tree for the full license text.
 */

// visionOS: where PlayStation VR2 Sense controllers point on the window
// (vision_window.h). An invisible RealityView covers the window; its space is
// the window's own, z = 0 on its surface and its centre at the origin, so a
// controller's aim ray is crossed with the window without knowing where the
// window is. The anchors' transforms stay hidden until accessory tracking is
// allowed and a SpatialTrackingSession runs.

#if os(visionOS)

import ARKit
import GameController
import RealityKit
import SwiftUI
import UIKit

@MainActor
private final class VisionAim: ObservableObject {
    let root = Entity()
    var windowSize = SIMD2<Float>(0, 0)   // metres
    var windowPoints = CGSize.zero

    private struct Hand {
        var anchor: AnchorEntity?
        var hand: Int32 = 0               // RARCH_VISION_HAND_*
    }
    /// GCController is not Sendable; the loader only reads it.
    private struct Device: @unchecked Sendable {
        let controller: GCController
    }
    private nonisolated static func source(for device: Device) async throws
        -> AnchoringComponent.AccessoryAnchoringSource {
        try await AnchoringComponent.AccessoryAnchoringSource(device: device.controller)
    }

    private var hands: [ObjectIdentifier: Hand] = [:]
    private var session: SpatialTrackingSession?
    private var trackingLive = false
    private var trackingBusy = false

    // The aim location's -Z points about 22 degrees above where a Sense
    // controller is held as a gun (measured on the headset), so the ray is
    // tipped down about the controller's own X axis.
    private static let pitchCos = Float(cos(22.0 * Double.pi / 180.0))
    private static let pitchSin = Float(sin(22.0 * Double.pi / 180.0))

    init() {
        for name in [NSNotification.Name.GCControllerDidConnect, .GCControllerDidDisconnect] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.refresh()
                    self?.runTracking()
                }
            }
        }
        // Refused before the window has focus or while the prompt is up:
        // asked again when the app comes to the front, not on a timer.
        NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.runTracking() }
        }
        refresh()
        runTracking()
    }

    private func runTracking() {
        guard !trackingLive, !trackingBusy, !hands.isEmpty else { return }
        trackingBusy = true
        Task { @MainActor in
            _ = await ARKitSession().requestAuthorization(for: [.accessoryTracking])
            let session = self.session ?? SpatialTrackingSession()
            self.session = session
            let unavailable = await session.run(SpatialTrackingSession.Configuration(tracking: [.accessory]))
            self.trackingBusy = false
            if let unavailable, unavailable.anchor.contains(.accessory) {
                return
            }
            self.trackingLive = true
        }
    }

    private func refresh() {
        let spatial = GCController.controllers().filter {
            $0.productCategory == GCProductCategorySpatialController
        }
        let live = Set(spatial.map { ObjectIdentifier($0) })
        for (id, hand) in hands where !live.contains(id) {
            hand.anchor?.removeFromParent()
            hands[id] = nil
        }
        for controller in spatial {
            let id = ObjectIdentifier(controller)
            guard hands[id] == nil else { continue }
            hands[id] = Hand()
            let device = Device(controller: controller)
            Task { @MainActor in
                guard let source = try? await VisionAim.source(for: device),
                      let location = source.locationName(named: "aim"),
                      self.hands[id] != nil else { return }
                let anchor = AnchorEntity(.accessory(from: source, location: location),
                                          trackingMode: .predicted)
                self.root.addChild(anchor)
                self.hands[id]?.anchor = anchor
                switch source.underlyingAccessory?.inherentChirality {
                case .left?:  self.hands[id]?.hand = 1
                case .right?: self.hands[id]?.hand = 2
                default:      self.hands[id]?.hand = 0
                }
            }
        }
    }

    func hand(of controller: ObjectIdentifier) -> Int32 {
        hands[controller]?.hand ?? 0
    }

    /// Where the anchor's ray crosses the window, 0...1 from its top left
    /// (outside that past it); nil when untracked or pointing away.
    private func hit(_ anchor: AnchorEntity) -> SIMD2<Float>? {
        guard anchor.isAnchored, windowSize.x > 0, windowSize.y > 0 else { return nil }
        let m      = anchor.transformMatrix(relativeTo: root)
        let origin = SIMD3<Float>(m.columns.3.x, m.columns.3.y, m.columns.3.z)
        let back   = simd_normalize(SIMD3<Float>(m.columns.2.x, m.columns.2.y, m.columns.2.z))
        let up     = simd_normalize(SIMD3<Float>(m.columns.1.x, m.columns.1.y, m.columns.1.z))
        let ahead  = -back * VisionAim.pitchCos - up * VisionAim.pitchSin
        guard ahead.z < -0.05, origin.z > 0 else { return nil }
        let at = origin + ahead * (-origin.z / ahead.z)
        return SIMD2<Float>(0.5 + at.x / windowSize.x, 0.5 - at.y / windowSize.y)
    }

    func aim(hand: Int32) -> (point: CGPoint, onWindow: Bool)? {
        // The hand asked for; failing that, one whose hand is not known yet
        var anchor = hands.values.first { $0.hand == hand }?.anchor
        if anchor == nil {
            anchor = hands.values.first { $0.hand == 0 }?.anchor
        }
        guard let anchor, let f = hit(anchor) else { return nil }
        let onWindow = f.x >= 0 && f.x <= 1 && f.y >= 0 && f.y <= 1
        return (CGPoint(x: CGFloat(f.x) * windowPoints.width,
                        y: CGFloat(f.y) * windowPoints.height), onWindow)
    }
}

private struct VisionAimView: View {
    @ObservedObject var aim: VisionAim
    @Environment(\.physicalMetrics) private var metrics

    var body: some View {
        GeometryReader { proxy in
            RealityView { content in
                content.add(aim.root)
            } update: { _ in
                aim.windowPoints = proxy.size
                aim.windowSize = SIMD2<Float>(Float(metrics.convert(proxy.size.width, to: .meters)),
                                              Float(metrics.convert(proxy.size.height, to: .meters)))
            }
        }
        .allowsHitTesting(false)
    }
}

@MainActor
private enum VisionAimLayer {
    static var aim: VisionAim?
    static var host: UIHostingController<VisionAimView>?
}

@_cdecl("rarch_vision_aim_attach")
func rarch_vision_aim_attach(_ window: UnsafeMutableRawPointer?) {
    guard let window else { return }
    let address = UInt(bitPattern: window)
    MainActor.assumeIsolated {
        guard VisionAimLayer.aim == nil,
              let raw = UnsafeMutableRawPointer(bitPattern: address) else { return }
        let ui   = Unmanaged<UIWindow>.fromOpaque(raw).takeUnretainedValue()
        let aim  = VisionAim()
        let host = UIHostingController(rootView: VisionAimView(aim: aim))
        host.view.backgroundColor        = .clear
        host.view.isUserInteractionEnabled = false
        host.view.frame                  = ui.bounds
        host.view.autoresizingMask       = [.flexibleWidth, .flexibleHeight]
        // It lies over the game: pads' presses that land on it go to the
        // Game Controller framework too, not turned into pinches
        let gc = GCEventInteraction()
        gc.handledEventTypes = .gamepad
        host.view.addInteraction(gc)
        ui.addSubview(host.view)
        VisionAimLayer.aim  = aim
        VisionAimLayer.host = host
    }
}

@_cdecl("rarch_vision_spatial_hand")
func rarch_vision_spatial_hand(_ controller: UnsafeRawPointer?) -> Int32 {
    guard let controller else { return 0 }
    let address = UInt(bitPattern: controller)
    return MainActor.assumeIsolated {
        guard let aim = VisionAimLayer.aim,
              let raw = UnsafeRawPointer(bitPattern: address) else { return 0 }
        let c = Unmanaged<GCController>.fromOpaque(raw).takeUnretainedValue()
        return aim.hand(of: ObjectIdentifier(c))
    }
}

@_cdecl("rarch_vision_aim")
func rarch_vision_aim(_ hand: Int32, _ x: UnsafeMutablePointer<Float>?,
                      _ y: UnsafeMutablePointer<Float>?,
                      _ onWindow: UnsafeMutablePointer<Bool>?) -> Bool {
    let xa = UInt(bitPattern: x), ya = UInt(bitPattern: y), oa = UInt(bitPattern: onWindow)
    return MainActor.assumeIsolated {
        guard let aim = VisionAimLayer.aim, let r = aim.aim(hand: hand) else { return false }
        UnsafeMutablePointer<Float>(bitPattern: xa)?.pointee = Float(r.point.x)
        UnsafeMutablePointer<Float>(bitPattern: ya)?.pointee = Float(r.point.y)
        UnsafeMutablePointer<Bool>(bitPattern: oa)?.pointee  = r.onWindow
        return true
    }
}

#endif
