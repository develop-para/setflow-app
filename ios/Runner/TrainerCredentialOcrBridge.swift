import Flutter
import ImageIO
import UIKit
import Vision

/// Vision stays on-device. Older systems without Korean support use manual entry.
final class TrainerCredentialOcrBridge: NSObject, FlutterPlugin {
  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: "com.teampara.setflow/credential_ocr",
      binaryMessenger: registrar.messenger()
    )
    registrar.addMethodCallDelegate(TrainerCredentialOcrBridge(), channel: channel)
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard call.method == "recognize" else {
      result(FlutterMethodNotImplemented)
      return
    }
    guard let arguments = call.arguments as? [String: Any],
      let bytes = arguments["bytes"] as? FlutterStandardTypedData,
      !bytes.data.isEmpty, bytes.data.count <= 4 * 1024 * 1024
    else {
      result(FlutterError(code: "invalid_image", message: "A certificate image up to 4MB is required.", details: nil))
      return
    }
    DispatchQueue.global(qos: .userInitiated).async {
      autoreleasepool {
        do {
          let request = VNRecognizeTextRequest()
          request.recognitionLevel = .accurate
          request.usesLanguageCorrection = false
          let languages = try VNRecognizeTextRequest.supportedRecognitionLanguages(
            for: .accurate, revision: request.revision
          )
          guard let korean = languages.first(where: { $0.hasPrefix("ko") }) else {
            DispatchQueue.main.async {
              result(FlutterError(code: "unsupported_language", message: "Korean recognition is unavailable on this system.", details: nil))
            }
            return
          }
          request.recognitionLanguages = [korean]
          guard let image = UIImage(data: bytes.data), let cgImage = image.cgImage else {
            DispatchQueue.main.async {
              result(FlutterError(code: "invalid_image", message: "The certificate image could not be read.", details: nil))
            }
            return
          }
          let handler = VNImageRequestHandler(
            cgImage: cgImage, orientation: Self.orientation(image.imageOrientation), options: [:]
          )
          try handler.perform([request])
          let text = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
          DispatchQueue.main.async { result(text) }
        } catch {
          DispatchQueue.main.async {
            result(FlutterError(code: "recognition_failed", message: "Certificate text recognition failed.", details: nil))
          }
        }
      }
    }
  }

  private static func orientation(_ value: UIImage.Orientation) -> CGImagePropertyOrientation {
    switch value {
    case .up: return .up
    case .down: return .down
    case .left: return .left
    case .right: return .right
    case .upMirrored: return .upMirrored
    case .downMirrored: return .downMirrored
    case .leftMirrored: return .leftMirrored
    case .rightMirrored: return .rightMirrored
    @unknown default: return .up
    }
  }
}
