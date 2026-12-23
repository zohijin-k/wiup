import CoreAudio

/// Only reads device running flags. Never opens an audio stream or identifies apps.
enum AudioActivity {
  static func idle() -> Bool { active() == false }
  /// nil means that at least one device could not be read and none reported use.
  static func active() -> Bool? {
    var address = AudioObjectPropertyAddress(
      mSelector: kAudioHardwarePropertyDevices,
      mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    let system = AudioObjectID(kAudioObjectSystemObject)
    var size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr,
      size > 0, Int(size) % MemoryLayout<AudioDeviceID>.stride == 0
    else { return nil }
    var devices = [AudioDeviceID](
      repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.stride)
    let requested = size
    let success = devices.withUnsafeMutableBytes { raw -> Bool in
      guard let data = raw.baseAddress else { return false }
      return AudioObjectGetPropertyData(system, &address, 0, nil, &size, data) == noErr
    }
    guard success, size == requested else { return nil }
    address.mSelector = kAudioDevicePropertyDeviceIsRunningSomewhere
    var readable = true
    for device in devices {
      var running: UInt32 = 1
      size = UInt32(MemoryLayout.size(ofValue: running))
      guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &running) == noErr,
        size == 4
      else {
        readable = false
        continue
      }
      if running != 0 { return true }
    }
    return readable ? false : nil
  }
}
