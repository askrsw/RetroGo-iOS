//
//  RetroRomActivityView.swift
//  RetroGo
//
//  Created by haharsw on 2026/2/11.
//  Copyright © 2026 haharsw. All rights reserved.
//
//  ---------------------------------------------------------------------------------
//  This file is part of RetroGo.
//  ---------------------------------------------------------------------------------
//
//  RetroGo is free software: you can redistribute it and/or modify
//  it under the terms of the GNU General Public License as published by
//  the Free Software Foundation, either version 3 of the License, or
//  (at your option) any later version.
//
//  RetroGo is distributed in the hope that it will be useful,
//  but WITHOUT ANY WARRANTY; without even the implied warranty of
//  MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
//  GNU General Public License for more details.
//
//  You should have received a copy of the GNU General Public License
//  along with this program.  If not, see <https://www.gnu.org/licenses/>.
//

import UIKit
import ObjcHelper

final class RetroRomActivityView: UIView {
    private let activityView = UIActivityIndicatorView(style: .medium)
    private let activityBkColorView = UIImageView(frame: .zero)
    private let activityHostView = UIView(frame: .zero)
    private let titleLabel = UILabel(frame: .zero)
    private let messageLabel = UILabel(frame: .zero)
    private let progressView = UIProgressView(progressViewStyle: .default)
    private let detailLabel = UILabel(frame: .zero)
    private let cancelSeparator = UIView(frame: .zero)
    private let cancelButton = UIButton(type: .system)
    private let maskLayer = CAShapeLayer()

    private let keepScreenAwake: Bool
    private var idleTimerAcquired = false
    private var previousIdleTimerDisabled = false
    private var cancelHandler: (() -> Void)?
    private var usesStableProgressLayout = false
    private var hasShownProgress = false
    private var hasShownDetail = false
    private var stableActiveMessageHeight: CGFloat = 0

    private var canDismiss: Bool = false
    private lazy var maskedView: OCMaskView? = OCMaskView { [weak self] in
        if let self, self.canDismiss {
            self.restoreIdleTimer()
            self.removeFromSuperview()
            self.maskedView = nil
            return true
        }
        return false
    }

    init(mainTitle: String,
         keepScreenAwake: Bool = false,
         cancelTitle: String? = nil,
         onCancel: (() -> Void)? = nil) {
        self.keepScreenAwake = keepScreenAwake
        self.cancelHandler = onCancel

        let w: CGFloat = min(360, DeviceConfig.screenWidth) - 40
        let h: CGFloat = 240
        let x: CGFloat = (DeviceConfig.screenWidth - w) * 0.5
        let y: CGFloat = DeviceConfig.screenHeight * 0.3
        super.init(frame: CGRect(x: x, y: y, width: w, height: h))

        maskedView?.bkColor = UIColor(named: "Color_defaultMaskBackground")
        backgroundColor = UIColor(named: "Color_importViewBackground")
        layer.cornerRadius = 12

        titleLabel.text = mainTitle
        messageLabel.text = mainTitle

        configUI()
        if let cancelTitle, onCancel != nil {
            cancelButton.setTitle(cancelTitle, for: .normal)
            cancelButton.isHidden = false
            cancelSeparator.isHidden = false
        }
        layoutUI()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        restoreIdleTimer()
    }

    override func layoutSubviews() {
        super.layoutSubviews()

        let radius: CGFloat = activityHostView.width * 0.5 + 20
        let path = UIBezierPath()
        path.move(to: CGPoint(x: 0, y: 0)) // Start at the top left corner
        path.addLine(to: CGPoint(x: bounds.midX - radius, y: 0)) // Go to the start of the arc
        path.addArc(withCenter: CGPoint(x: bounds.midX, y: 0), radius: radius, startAngle: .pi, endAngle: 0, clockwise: true) // Add the arc
        path.addLine(to: CGPoint(x: bounds.maxX, y: 0)) // Go to the top right corner
        path.addLine(to: CGPoint(x: bounds.maxX, y: bounds.maxY)) // Go to the bottom right corner
        path.addLine(to: CGPoint(x: 0, y: bounds.maxY)) // Go to the bottom left corner
        path.close() // Close the path

        maskLayer.path = path.cgPath
        if layer.mask !== maskLayer {
            layer.mask = maskLayer
        }
    }

    func install() {
        guard let maskedView = maskedView else { return }

        acquireIdleTimer()
        updateLayout()

        maskedView.alpha = 0

        maskedView.install()
        maskedView.addSubview(self)

        // Force a layout pass before the fade-in starts. `layoutSubviews`
        // builds the `CAShapeLayer` bezier mask that gives the panel its
        // rounded-corner-with-top-notch shape; without this, the first
        // visible frame is the un-masked rectangle and we get a one-frame
        // shape pop as the mask gets applied next runloop.
        maskedView.layoutIfNeeded()

        // Cross-fade in. `deleteItem` and similar entry points install
        // this view synchronously from a UIAlertAction handler — at that
        // moment the alert is still mid-dismiss, so a hard alpha=1 attach
        // overlaps visibly with the alert's exit animation. A short
        // fade lets the two transitions overlap gracefully instead.
        UIView.animate(withDuration: 0.2,
                       delay: 0,
                       options: [.curveEaseOut, .allowUserInteraction]) {
            maskedView.alpha = 1
        }
    }

    func dismiss(animated: Bool = true) {
        let work = {
            self.restoreIdleTimer()
            if self.activityView.isAnimating {
                self.activityView.stopAnimating()
            }
            guard let mask = self.maskedView else {
                self.removeFromSuperview()
                return
            }
            self.maskedView = nil
            mask.isUserInteractionEnabled = false
            self.isUserInteractionEnabled = false

            if animated {
                UIView.animate(withDuration: 0.18,
                               delay: 0,
                               options: [.curveEaseIn, .beginFromCurrentState]) {
                    mask.alpha = 0
                } completion: { _ in
                    self.removeFromSuperview()
                    mask.removeFromSuperview()
                }
            } else {
                self.removeFromSuperview()
                mask.removeFromSuperview()
            }
        }

        if Thread.isMainThread {
            work()
        } else {
            DispatchQueue.main.async(execute: work)
        }
    }

    /// Queued imports surface terminal notices together after the last worker.
    func finishQueuedImport() -> String? {
        let notice = canDismiss ? messageLabel.text : nil
        restoreIdleTimer()
        if activityView.isAnimating {
            activityView.stopAnimating()
        }
        removeFromSuperview()
        maskedView?.removeFromSuperview()
        maskedView = nil
        return notice
    }

    func activeMessage(_ message: String, title: String) {
        let work = {
            if self.activityView.isHidden {
                self.activityBkColorView.image = nil
                self.activityBkColorView.backgroundColor = .mainColor
                self.activityView.isHidden = false
            }
            if !self.activityView.isAnimating {
                self.activityView.startAnimating()
            }
            self.titleLabel.text = title
            self.messageLabel.text = message
            self.messageLabel.numberOfLines = 0
            self.messageLabel.lineBreakMode = .byTruncatingHead
            self.usesStableProgressLayout = false
            self.hasShownProgress = false
            self.hasShownDetail = false
            self.progressView.isHidden = true
            self.progressView.progress = 0
            self.detailLabel.text = nil
            self.detailLabel.isHidden = true

            self.updateLayout()
        }

        if Thread.isMainThread {
            work()
        } else {
            DispatchQueue.main.async(execute: work)
        }
    }

    func updateProgress(_ progress: Float?, detail: String? = nil, message: String? = nil, title: String? = nil) {
        let work = {
            if self.activityView.isHidden {
                self.activityBkColorView.image = nil
                self.activityBkColorView.backgroundColor = .mainColor
                self.activityView.isHidden = false
            }
            if !self.activityView.isAnimating {
                self.activityView.startAnimating()
            }
            self.usesStableProgressLayout = true
            self.messageLabel.numberOfLines = 2
            self.messageLabel.lineBreakMode = .byTruncatingMiddle
            if let title {
                self.titleLabel.text = title
            }
            if let message {
                self.messageLabel.text = message
            }
            if let progress {
                let clamped = max(0, min(1, progress))
                self.hasShownProgress = true
                self.progressView.isHidden = false
                self.progressView.setProgress(clamped, animated: clamped > self.progressView.progress)
            } else if self.hasShownProgress {
                self.progressView.isHidden = false
                self.progressView.setProgress(0, animated: false)
            } else {
                self.progressView.isHidden = true
                self.progressView.progress = 0
            }
            if let detail, !detail.isEmpty {
                self.hasShownDetail = true
                self.detailLabel.text = detail
                self.detailLabel.isHidden = false
            } else if self.hasShownDetail {
                self.detailLabel.text = nil
                self.detailLabel.isHidden = false
            } else {
                self.detailLabel.text = nil
                self.detailLabel.isHidden = true
            }

            self.updateLayout()
        }

        if Thread.isMainThread {
            work()
        } else {
            DispatchQueue.main.async(execute: work)
        }
    }

    func infoMessage(_ message: String, title: String?, canDismiss: Bool) {
        showMessage(message, title: title, icon: Self.infoIcon, canDismiss: canDismiss)
    }

    func errorMessage(_ message: String, title: String?, canDismiss: Bool) {
        showMessage(message, title: title, icon: Self.errorIcon, canDismiss: canDismiss)
    }

    func successMessage(_ message: String, title: String?, canDismiss: Bool) {
        showMessage(message, title: title, icon: Self.successIcon, canDismiss: canDismiss)
    }
}

extension RetroRomActivityView {
    private static let infoIcon = UIImage(systemName: "info.circle.fill", withConfiguration: UIImage.SymbolConfiguration(paletteColors: [.white, .systemBlue]))
    private static let errorIcon = UIImage(systemName: "xmark.octagon.fill", withConfiguration: UIImage.SymbolConfiguration(paletteColors: [.white, .systemRed]))
    private static let successIcon = UIImage(systemName: "checkmark.circle.fill", withConfiguration: UIImage.SymbolConfiguration(paletteColors: [.white, .systemGreen]))

    private func acquireIdleTimer() {
        guard keepScreenAwake, !idleTimerAcquired else { return }
        idleTimerAcquired = true
        previousIdleTimerDisabled = UIApplication.shared.isIdleTimerDisabled
        UIApplication.shared.isIdleTimerDisabled = true
    }

    private func restoreIdleTimer() {
        guard idleTimerAcquired else { return }
        idleTimerAcquired = false
        let previous = previousIdleTimerDisabled
        if Thread.isMainThread {
            UIApplication.shared.isIdleTimerDisabled = previous
        } else {
            DispatchQueue.main.async {
                UIApplication.shared.isIdleTimerDisabled = previous
            }
        }
    }

    @objc private func handleCancelTap() {
        Vibration.selection.vibrate()
        let handler = cancelHandler
        cancelHandler = nil
        cancelButton.isHidden = true
        cancelSeparator.isHidden = true
        updateLayout()
        handler?()
    }

    private func showMessage(_ message: String, title: String?, icon: UIImage?,  canDismiss: Bool) {

        let work = {
            self.restoreIdleTimer()
            if self.activityView.isAnimating {
                self.activityView.stopAnimating()
            }
            if self.activityView.isHidden == false {
                self.activityView.isHidden = true
            }

            self.activityBkColorView.backgroundColor = .clear
            self.activityBkColorView.image = icon
            self.canDismiss = canDismiss
            self.usesStableProgressLayout = false
            self.hasShownProgress = false
            self.hasShownDetail = false
            self.stableActiveMessageHeight = 0
            self.messageLabel.numberOfLines = 0
            self.messageLabel.lineBreakMode = .byTruncatingHead
            self.titleLabel.text = title
            self.messageLabel.text = message
            self.progressView.isHidden = true
            self.progressView.progress = 0
            self.detailLabel.text = nil
            self.detailLabel.isHidden = true
            self.cancelHandler = nil
            self.cancelButton.isHidden = true
            self.cancelSeparator.isHidden = true

            self.updateLayout()
        }

        if Thread.isMainThread {
            work()
        } else {
            DispatchQueue.main.async(execute: work)
        }
    }

    private func updateLayout() {
        let horizontalPadding: CGFloat = 20
        let contentWidth: CGFloat = width - horizontalPadding * 2
        let constrainedSize = CGSize(width: contentWidth, height: 0)

        if let title = titleLabel.text, !title.isEmpty, let font = titleLabel.font {
            let titleHeight = max(ceil(font.lineHeight),
                                  titleLabel.sizeThatFits(CGSize(width: contentWidth, height: .greatestFiniteMagnitude)).height)
            titleLabel.frame = CGRect(x: horizontalPadding, y: activityHostView.frame.maxY + 5, width: contentWidth, height: titleHeight)
        } else {
            titleLabel.frame = CGRect(x: horizontalPadding, y: activityHostView.frame.maxY + 5, width: contentWidth, height: 0)
        }

        let messageHeight: CGFloat
        if usesStableProgressLayout, let font = messageLabel.font {
            messageHeight = ceil(font.lineHeight * 2)
        } else if let message = messageLabel.text, !message.isEmpty, let font = messageLabel.font {
            let measured = (message as NSString).renderedSize(with: font, constrainedTo: constrainedSize).height
            if !canDismiss {
                stableActiveMessageHeight = max(stableActiveMessageHeight, measured)
                messageHeight = stableActiveMessageHeight
            } else {
                messageHeight = measured
            }
        } else {
            messageHeight = 0
        }
        messageLabel.frame = CGRect(x: horizontalPadding, y: titleLabel.frame.maxY + 12, width: contentWidth, height: messageHeight)

        var currentMaxY = messageLabel.frame.maxY

        if !progressView.isHidden {
            let progressY = currentMaxY + 14
            progressView.frame = CGRect(x: horizontalPadding, y: progressY, width: contentWidth, height: 4)
            currentMaxY = progressView.frame.maxY
        }

        if !detailLabel.isHidden {
            let detailHeight: CGFloat
            if usesStableProgressLayout, let font = detailLabel.font {
                detailHeight = ceil(font.lineHeight)
            } else if let detail = detailLabel.text, !detail.isEmpty, let font = detailLabel.font {
                detailHeight = (detail as NSString).renderedSize(with: font, constrainedTo: constrainedSize).height
            } else {
                detailHeight = 0
            }
            let detailY = currentMaxY + 8
            detailLabel.frame = CGRect(x: horizontalPadding, y: detailY, width: contentWidth, height: detailHeight)
            currentMaxY = detailLabel.frame.maxY
        }

        let newHeight: CGFloat
        if !cancelButton.isHidden {
            let separatorHeight = 1.0 / UIScreen.main.scale
            cancelSeparator.frame = CGRect(x: 0, y: currentMaxY + 18, width: width, height: separatorHeight)
            cancelButton.frame = CGRect(x: 0, y: cancelSeparator.frame.maxY, width: width, height: 44)
            newHeight = cancelButton.frame.maxY
        } else {
            newHeight = currentMaxY + 20
        }

        if abs(self.height - newHeight) > 0.5 {
            self.height = newHeight
            setNeedsLayout()
            layoutIfNeeded()
        }
    }

    private func configUI() {
        activityHostView.backgroundColor = backgroundColor
        addSubview(activityHostView)

        activityBkColorView.backgroundColor = .mainColor
        activityBkColorView.clipsToBounds = true
        activityHostView.addSubview(activityBkColorView)

        activityView.color = .systemBackground
        activityBkColorView.addSubview(activityView)

        titleLabel.textAlignment = .center
        titleLabel.font = UIFont.boldSystemFont(ofSize: UIFont.labelFontSize)
        titleLabel.numberOfLines = 1
        addSubview(titleLabel)

        messageLabel.numberOfLines = 0
        messageLabel.lineBreakMode = .byTruncatingHead
        messageLabel.textAlignment = .center
        messageLabel.font = UIFont.systemFont(ofSize: UIFont.labelFontSize - 2)
        addSubview(messageLabel)

        progressView.progressTintColor = .mainColor
        progressView.trackTintColor = .tertiarySystemFill
        progressView.layer.cornerRadius = 2
        progressView.clipsToBounds = true
        progressView.isHidden = true
        addSubview(progressView)

        detailLabel.numberOfLines = 0
        detailLabel.lineBreakMode = .byTruncatingMiddle
        detailLabel.textAlignment = .center
        detailLabel.font = UIFont.monospacedDigitSystemFont(ofSize: UIFont.smallSystemFontSize, weight: .regular)
        detailLabel.textColor = .secondaryLabel
        detailLabel.isHidden = true
        addSubview(detailLabel)

        cancelSeparator.backgroundColor = .separator
        cancelSeparator.isHidden = true
        addSubview(cancelSeparator)

        cancelButton.setTitleColor(.mainColor, for: .normal)
        cancelButton.titleLabel?.font = UIFont.systemFont(ofSize: UIFont.buttonFontSize, weight: .medium)
        cancelButton.isHidden = true
        cancelButton.addTarget(self, action: #selector(handleCancelTap), for: .touchUpInside)
        addSubview(cancelButton)
    }

    private func layoutUI() {
        activityView.sizeToFit()
        let activitySize = activityView.size

        do {
            let w: CGFloat = activitySize.width + 30
            let h: CGFloat = activitySize.height + 30
            let x: CGFloat = (width - w) * 0.5
            let y: CGFloat = 0 - h * 0.5
            activityHostView.layer.cornerRadius = w / 2
            activityHostView.frame = CGRect(x: x, y: y, width: w, height: h)
        }

        do {
            let w: CGFloat = activitySize.width + 20
            let h: CGFloat = activitySize.height + 20
            let x: CGFloat = (activityHostView.width - w) * 0.5
            let y: CGFloat = (activityHostView.height - h) * 0.5
            activityBkColorView.layer.cornerRadius = w / 2
            activityBkColorView.frame = CGRect(x: x, y: y, width: w, height: h)
        }

        do {
            let w: CGFloat = activitySize.width
            let h: CGFloat = activitySize.height
            let x: CGFloat = (activityBkColorView.width - w) * 0.5
            let y: CGFloat = (activityBkColorView.height - h) * 0.5
            activityView.frame = CGRect(x: x, y: y, width: w, height: h)
        }

        updateLayout()
    }
}
