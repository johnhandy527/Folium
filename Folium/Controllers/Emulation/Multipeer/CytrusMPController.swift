//
//  CytrusMPController.swift
//  Folium
//
//  The guest side of 3DS multiplayer: this device runs no core at all, it shows
//  the two screens the host is streaming and sends controller, circle pad and
//  touch input back over the link.
//

import ConstraintKit
import ExtensionsKit
import FontKit
import UIKit

import Cytrus

class CytrusMPController : ControlsController {
    private var touchGestureRecogniser: UILongPressGestureRecognizer? = nil
    
    override func viewDidLoad() {
        super.viewDidLoad()
        
        usedForMultiplayer = true
        system = .cytrus
        
        stackView = UIStackView()
        guard let stackView: UIStackView else {
            return
        }
        stackView.translatesAutoresizingMaskIntoConstraints = false
        stackView.alignment = .center
        stackView.axis = .horizontal
        stackView.clipsToBounds = false
        stackView.distribution = .equalSpacing
        stackView.spacing = 20
        view.addSubview(stackView)
        
        let settingsConfiguration: UIButton.Configuration = .configuration(.medium, .capsule, UIImage(systemName: "ellipsis"), nil, .medium)
        settingsButton = .button(with: settingsConfiguration,
                                 actions: ({ _ in }, { _ in }), UIMenu(preferredElementSize: .medium, children: [
                                    UIDeferredMenuElement.uncached { completion in
                                        completion([
                                            UIAction(title: "Disconnect", image: UIImage(systemName: "wifi.slash"), attributes: .destructive) { action in
                                                LinkManager.shared.leave()
                                            }
                                        ])
                                    }
                                 ]))
        guard let settingsButton else {
            return
        }
        
        let selectConfiguration: UIButton.Configuration = .configuration(.medium, .capsule, UIImage(systemName: "minus"), nil, .medium)
        selectButton = .button(with: selectConfiguration, actions: ({ _ in
            self.press(button: .select)
        }, { _ in
            self.release(button: .select)
        }))
        guard let selectButton else {
            return
        }
        
        let startConfiguration: UIButton.Configuration = .configuration(.medium, .capsule, UIImage(systemName: "plus"), nil, .medium)
        startButton = .button(with: startConfiguration, actions: ({ _ in
            self.press(button: .start)
        }, { _ in
            self.release(button: .start)
        }))
        guard let startButton else {
            return
        }
        
        // D-pad
        let upConfiguration: UIButton.Configuration = .configuration(.large, .capsule, UIImage(systemName: "chevron.up"))
        upButton = .button(with: upConfiguration, actions: ({ _ in
            self.press(button: .up)
        }, { _ in
            self.release(button: .up)
        }))
        guard let upButton else {
            return
        }
        view.addSubview(upButton)
        
        let downConfiguration: UIButton.Configuration = .configuration(.large, .capsule, UIImage(systemName: "chevron.down"))
        downButton = .button(with: downConfiguration, actions: ({ _ in
            self.press(button: .down)
        }, { _ in
            self.release(button: .down)
        }))
        guard let downButton else {
            return
        }
        view.addSubview(downButton)
        
        let leftConfiguration: UIButton.Configuration = .configuration(.large, .capsule, UIImage(systemName: "chevron.left"))
        leftButton = .button(with: leftConfiguration, actions: ({ _ in
            self.press(button: .left)
        }, { _ in
            self.release(button: .left)
        }))
        guard let leftButton else {
            return
        }
        view.addSubview(leftButton)
        
        let rightConfiguration: UIButton.Configuration = .configuration(.large, .capsule, UIImage(systemName: "chevron.right"))
        rightButton = .button(with: rightConfiguration, actions: ({ _ in
            self.press(button: .right)
        }, { _ in
            self.release(button: .right)
        }))
        guard let rightButton else {
            return
        }
        view.addSubview(rightButton)
        
        // Face buttons
        let southConfiguration: UIButton.Configuration = .configuration(.large, .capsule, nil, "B", .large, .systemYellow)
        southButton = .button(with: southConfiguration, actions: ({ _ in
            self.press(button: .b)
        }, { _ in
            self.release(button: .b)
        }))
        guard let southButton else {
            return
        }
        view.addSubview(southButton)
        
        let eastConfiguration: UIButton.Configuration = .configuration(.large, .capsule, nil, "A", .large, .systemRed)
        eastButton = .button(with: eastConfiguration, actions: ({ _ in
            self.press(button: .a)
        }, { _ in
            self.release(button: .a)
        }))
        guard let eastButton else {
            return
        }
        view.addSubview(eastButton)
        
        let northConfiguration: UIButton.Configuration = .configuration(.large, .capsule, nil, "X", .large, .systemBlue)
        northButton = .button(with: northConfiguration, actions: ({ _ in
            self.press(button: .x)
        }, { _ in
            self.release(button: .x)
        }))
        guard let northButton else {
            return
        }
        view.addSubview(northButton)
        
        let westConfiguration: UIButton.Configuration = .configuration(.large, .capsule, nil, "Y", .large, .systemGreen)
        westButton = .button(with: westConfiguration, actions: ({ _ in
            self.press(button: .y)
        }, { _ in
            self.release(button: .y)
        }))
        guard let westButton else {
            return
        }
        view.addSubview(westButton)
        
        // Shoulders
        let l1Configuration: UIButton.Configuration = .configuration(.large, .capsule, nil, "L", .large)
        l1Button = .button(with: l1Configuration, actions: ({ _ in
            self.press(button: .leftTrigger)
        }, { _ in
            self.release(button: .leftTrigger)
        }))
        guard let l1Button else {
            return
        }
        view.addSubview(l1Button)
        
        let l2Configuration: UIButton.Configuration = .configuration(.large, .capsule, nil, "ZL", .large)
        l2Button = .button(with: l2Configuration, actions: ({ _ in
            self.press(button: .zl)
        }, { _ in
            self.release(button: .zl)
        }))
        guard let l2Button else {
            return
        }
        view.addSubview(l2Button)
        
        let r1Configuration: UIButton.Configuration = .configuration(.large, .capsule, nil, "R", .large)
        r1Button = .button(with: r1Configuration, actions: ({ _ in
            self.press(button: .rightTrigger)
        }, { _ in
            self.release(button: .rightTrigger)
        }))
        guard let r1Button else {
            return
        }
        view.addSubview(r1Button)
        
        let r2Configuration: UIButton.Configuration = .configuration(.large, .capsule, nil, "ZR", .large)
        r2Button = .button(with: r2Configuration, actions: ({ _ in
            self.press(button: .zr)
        }, { _ in
            self.release(button: .zr)
        }))
        guard let r2Button else {
            return
        }
        view.addSubview(r2Button)
        
        // Circle pad and C-stick
        leftThumbstickView = ThumbstickView(minValue: -1, maxValue: 1)
        guard let leftThumbstickView else {
            return
        }
        leftThumbstickView.translatesAutoresizingMaskIntoConstraints = false
        leftThumbstickView.didDrag = { position in
            self.send(thumbstick: CytrusButton.circlePad.int32, x: position.x, y: position.y, system: .cytrus)
        }
        leftThumbstickView.didUndrag = {
            self.send(thumbstick: CytrusButton.circlePad.int32, x: 0, y: 0, system: .cytrus)
        }
        leftThumbstickView.didClick = {}
        leftThumbstickView.didUnclick = {}
        view.addSubview(leftThumbstickView)
        
        rightThumbstickView = ThumbstickView(minValue: -1, maxValue: 1)
        guard let rightThumbstickView else {
            return
        }
        rightThumbstickView.translatesAutoresizingMaskIntoConstraints = false
        rightThumbstickView.didDrag = { position in
            self.send(thumbstick: CytrusButton.cStick.int32, x: position.x, y: position.y, system: .cytrus)
        }
        rightThumbstickView.didUndrag = {
            self.send(thumbstick: CytrusButton.cStick.int32, x: 0, y: 0, system: .cytrus)
        }
        rightThumbstickView.didClick = {}
        rightThumbstickView.didUnclick = {}
        view.addSubview(rightThumbstickView)
        
        stackView.addArrangedSubview(selectButton)
        stackView.addArrangedSubview(settingsButton)
        stackView.addArrangedSubview(startButton)
        
        configureConstraintsForCytrus()
        reconfigureConstraintsForCytrusMP()
        configureCommonConstraints()
        
        // Tapping the bottom screen sends a touch to the host, converted to
        // normalised coordinates so it lands in the right place on their screen.
        let touchGestureRecogniser: UILongPressGestureRecognizer = UILongPressGestureRecognizer(target: self, action: #selector(didTouchBottomScreen(_:)))
        touchGestureRecogniser.minimumPressDuration = 0
        touchGestureRecogniser.allowableMovement = .greatestFiniteMagnitude
        secondaryRenderingView?.addGestureRecognizer(touchGestureRecogniser)
        self.touchGestureRecogniser = touchGestureRecogniser
        
        let isPad: Bool = traitCollection.userInterfaceIdiom == .pad
#if targetEnvironment(simulator)
        view.addConstraints(isPad ? constraints.pad.portrait : constraints.phone.portrait)
#else
        if view.bounds.height > view.bounds.width {
            view.addConstraints(isPad ? constraints.pad.portrait : constraints.phone.portrait)
        } else {
            view.addConstraints(isPad ? constraints.pad.landscape : constraints.phone.landscape)
        }
#endif
        view.addConstraints(commonConstraints)
    }
    
    func press(button: CytrusButton) {
        send(button: button, pressed: true, system: .cytrus)
    }
    
    func release(button: CytrusButton) {
        send(button: button, pressed: false, system: .cytrus)
    }
    
    override nonisolated func receive(frames: (primary: UIImage, secondary: UIImage)) {
        Task { @MainActor in
            guard let primaryRenderingView: UIImageView = self.primaryRenderingView as? UIImageView,
                  let primaryBackgroundRenderingView: UIImageView = self.primaryBackgroundRenderingView as? UIImageView,
                  let secondaryRenderingView: UIImageView = self.secondaryRenderingView as? UIImageView,
                  let secondaryBackgroundRenderingView: UIImageView = self.secondaryBackgroundRenderingView as? UIImageView else {
                return
            }
            
            primaryRenderingView.image = frames.primary
            primaryBackgroundRenderingView.image = frames.primary
            
            secondaryRenderingView.image = frames.secondary
            secondaryBackgroundRenderingView.image = frames.secondary
        }
    }
    
    override nonisolated func receive(frame: UIImage) {
        receive(frames: (primary: frame, secondary: frame))
    }
    
    override func linkStateDidChange(_ state: LinkManager.State) {
        // A guest never streams, it only watches.
        ScreenStreamer.shared.stop()
    }
    
    @objc private func didTouchBottomScreen(_ gestureRecogniser: UILongPressGestureRecognizer) {
        guard let secondaryRenderingView else {
            return
        }
        
        let size: CGSize = secondaryRenderingView.bounds.size
        guard size.width > 0, size.height > 0 else {
            return
        }
        
        let point: CGPoint = gestureRecogniser.location(in: secondaryRenderingView)
        let x: Float = Float(min(max(point.x / size.width, 0.0), 1.0))
        let y: Float = Float(min(max(point.y / size.height, 0.0), 1.0))
        
        let phase: P2P.Cytrus.Touch.Phase = switch gestureRecogniser.state {
        case .began:
            .began
        case .changed:
            .moved
        default:
            .ended
        }
        
        send(touch: P2P.Cytrus.Touch(phase: phase, x: x, y: y), system: .cytrus)
    }
}

extension CytrusMPController {
    func reconfigureConstraintsForCytrusMP() {
        guard let stackView: UIStackView,
              let selectButton: UIButton, let startButton: UIButton,
              let upButton: UIButton, let downButton: UIButton, let leftButton: UIButton, let rightButton: UIButton,
              let southButton: UIButton, let eastButton: UIButton, let northButton: UIButton, let westButton: UIButton,
              let l1Button: UIButton, let l2Button: UIButton, let r1Button: UIButton, let r2Button: UIButton,
              let leftThumbstickView: ThumbstickView, let rightThumbstickView: ThumbstickView else {
            return
        }
        
        let buttons: [NSLayoutConstraint] = [
            southButton.bottom.constraint(equalTo: startButton.salg.top),
            southButton.right.constraint(equalTo: eastButton.salg.left),
            
            eastButton.bottom.constraint(equalTo: southButton.salg.top),
            eastButton.right.constraint(equalTo: view.salg.right, constant: -20.0),
            
            northButton.bottom.constraint(equalTo: eastButton.salg.top),
            northButton.right.constraint(equalTo: eastButton.salg.left),
            
            westButton.bottom.constraint(equalTo: southButton.salg.top),
            westButton.right.constraint(equalTo: southButton.salg.left),
            
            upButton.left.constraint(equalTo: leftButton.salg.right),
            upButton.bottom.constraint(equalTo: leftButton.salg.top),
            
            leftButton.left.constraint(equalTo: view.salg.left, constant: 20.0),
            leftButton.bottom.constraint(equalTo: downButton.salg.top),
            
            downButton.left.constraint(equalTo: leftButton.salg.right),
            downButton.bottom.constraint(equalTo: selectButton.salg.top),
            
            rightButton.left.constraint(equalTo: downButton.salg.right),
            rightButton.bottom.constraint(equalTo: downButton.salg.top)
        ]
        
        let shoulders: [NSLayoutConstraint] = [
            l1Button.left.constraint(equalTo: view.salg.left, constant: 20.0),
            l1Button.bottom.constraint(equalTo: upButton.salg.top, constant: -20.0),
            l1Button.width.constraint(equalTo: l1Button.salg.height, multiplier: 3.0 / 2.0),
            
            l2Button.left.constraint(equalTo: l1Button.salg.right, constant: 20.0),
            l2Button.centerY.constraint(equalTo: l1Button.salg.centerY),
            l2Button.width.constraint(equalTo: l2Button.salg.height, multiplier: 3.0 / 2.0),
            
            r1Button.right.constraint(equalTo: view.salg.right, constant: -20.0),
            r1Button.bottom.constraint(equalTo: upButton.salg.top, constant: -20.0),
            r1Button.width.constraint(equalTo: r1Button.salg.height, multiplier: 3.0 / 2.0),
            
            r2Button.right.constraint(equalTo: r1Button.salg.left, constant: -20.0),
            r2Button.centerY.constraint(equalTo: r1Button.salg.centerY),
            r2Button.width.constraint(equalTo: r2Button.salg.height, multiplier: 3.0 / 2.0)
        ]
        
        let thumbsticks: [NSLayoutConstraint] = [
            leftThumbstickView.top.constraint(equalTo: upButton.salg.top),
            leftThumbstickView.left.constraint(equalTo: leftButton.salg.left),
            leftThumbstickView.bottom.constraint(equalTo: downButton.salg.bottom),
            leftThumbstickView.right.constraint(equalTo: rightButton.salg.right),
            
            rightThumbstickView.top.constraint(equalTo: northButton.salg.top),
            rightThumbstickView.left.constraint(equalTo: westButton.salg.left),
            rightThumbstickView.bottom.constraint(equalTo: southButton.salg.bottom),
            rightThumbstickView.right.constraint(equalTo: eastButton.salg.right)
        ]
        
        let stack: [NSLayoutConstraint] = [
            stackView.bottom.constraint(equalTo: view.salg.bottom, constant: -20.0),
            stackView.centerX.constraint(equalTo: view.salg.centerX)
        ]
        
        // The controls are laid out over the streamed screens, the same way the
        // host controller lays them over the Metal views.
        constraints.pad.portrait.append(contentsOf: buttons)
        constraints.pad.portrait.append(contentsOf: shoulders)
        constraints.pad.portrait.append(contentsOf: thumbsticks)
        constraints.pad.portrait.append(contentsOf: stack)
        
        constraints.pad.landscape.append(contentsOf: buttons)
        constraints.pad.landscape.append(contentsOf: shoulders)
        constraints.pad.landscape.append(contentsOf: thumbsticks)
        constraints.pad.landscape.append(contentsOf: stack)
        
        constraints.phone.portrait.append(contentsOf: buttons)
        constraints.phone.portrait.append(contentsOf: shoulders)
        constraints.phone.portrait.append(contentsOf: thumbsticks)
        constraints.phone.portrait.append(contentsOf: stack)
        
        constraints.phone.landscape.append(contentsOf: buttons)
        constraints.phone.landscape.append(contentsOf: shoulders)
        constraints.phone.landscape.append(contentsOf: thumbsticks)
        constraints.phone.landscape.append(contentsOf: stack)
    }
}
