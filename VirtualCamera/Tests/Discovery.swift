import AVFoundation
// List cameras exactly as a desktop AVFoundation client does. No capture session.
let discovery=AVCaptureDevice.DiscoverySession(deviceTypes:[.external,.builtInWideAngleCamera],mediaType:.video,position:.unspecified)
let match=discovery.devices.first { $0.localizedName=="VirtualCamera4Mac" }
if let match {
    print("AVFoundation: \(match.localizedName), connected=\(match.isConnected), inUse=\(match.isInUseByAnotherApplication)")
    exit(match.isConnected ? 0 : 1)
}
print("VirtualCamera4Mac not found in AVFoundation")
exit(1)
