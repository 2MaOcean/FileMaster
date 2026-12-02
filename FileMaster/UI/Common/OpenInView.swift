import SwiftUI
import UIKit

/// 「用其他应用打开」（UIDocumentInteractionController 包装）
struct OpenInView: UIViewControllerRepresentable {
    let url: URL

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIViewController(context: Context) -> UIViewController {
        let host = UIViewController()
        host.view.backgroundColor = .clear
        context.coordinator.controller = UIDocumentInteractionController(url: url)
        context.coordinator.controller?.delegate = context.coordinator
        context.coordinator.host = host
        return host
    }

    func updateUIViewController(_ uiViewController: UIViewController, context: Context) {
        DispatchQueue.main.async {
            context.coordinator.presentOnce()
        }
    }

    final class Coordinator: NSObject, UIDocumentInteractionControllerDelegate {
        var controller: UIDocumentInteractionController?
        weak var host: UIViewController?
        var presented = false

        func presentOnce() {
            guard !presented, let c = controller, let h = host else { return }
            presented = true
            c.presentOpenInMenu(from: h.view.bounds.insetBy(dx: h.view.bounds.width / 2 - 1, dy: h.view.bounds.height / 2 - 1),
                                in: h.view, animated: true)
        }
    }
}
