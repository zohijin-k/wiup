import CoreAudio

/// Only reads device running flags. Never opens an audio stream or identifies apps.
enum AudioActivity {
  static func idle() -> Bool {
    var address = AudioObjectPropertyAddress(
      mSelector: kAudioHardwarePropertyDevices,
      mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    let system = AudioObjectID(kAudioObjectSystemObject)
    var size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr,
      size > 0, Int(size) % MemoryLayout<AudioDeviceID>.stride == 0
    else { return false }
    var devices = [AudioDeviceID](
      repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.stride)
    let requested = size
    let success = devices.withUnsafeMutableBytes { raw -> Bool in
      guard let data = raw.baseAddress else { return false }
      return AudioObjectGetPropertyData(system, &address, 0, nil, &size, data) == noErr
    }
    guard success, size == requested else { return false }
    address.mSelector = kAudioDevicePropertyDeviceIsRunningSomewhere
    for device in devices {
      var running: UInt32 = 1
      size = UInt32(MemoryLayout.size(ofValue: running))
      guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &running) == noErr,
        size == 4, running == 0
      else { return false }
    }
    return true
  }
}
