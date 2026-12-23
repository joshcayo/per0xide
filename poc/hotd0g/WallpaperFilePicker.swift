//
//  WallpaperFilePicker.swift
//  per0xide
//
//  Document picker in copy mode, adapted from GestaltX's CustomizationFilePicker.
//  Copy mode gives the app its own readable copy of the picked pack.
//

import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct WallpaperFilePicker: UIViewControllerRepresentable {
    @Environment(\.dismiss) private var dismiss
    let allowedTypes: [UTType]
    let complete: (Result<URL, Error>) -> Void

    init(
        allowedTypes: [UTType] = [.data, .zip],
        complete: @escaping (Result<URL, Error>) -> Void
    ) {
        self.allowedTypes = allowedTypes
        self.complete = complete
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(complete, cancel: { dismiss() })
    }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: allowedTypes, asCopy: true)
        picker.delegate = context.coordinator
        picker.allowsMultipleSelection = false
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let complete: (Result<URL, Error>) -> Void
        let cancel: () -> Void

        init(_ complete: @escaping (Result<URL, Error>) -> Void, cancel: @escaping () -> Void) {
            self.complete = complete
            self.cancel = cancel
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            cancel()
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            guard let url = urls.first else {
                cancel()
                return
            }
            complete(.success(url))
        }
    }
}
