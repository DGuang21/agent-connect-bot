import Foundation
do {
  let input = FileHandle.standardInput.readDataToEndOfFile()
  let request = try JSONSerialization.jsonObject(with: input) as! [String: String]
  let result: [String: String]
  switch request["operation"] {
  case "create": result = try DeviceKeys.create()
  case "get": result = try DeviceKeys.get(request["keyId"] ?? "")
  case "sign": result = try DeviceKeys.sign(request["keyId"] ?? "", request["payload"] ?? "")
  case "delete": try DeviceKeys.delete(request["keyId"] ?? ""); result = [:]
  default: throw DeviceKeyError.failed("Unknown key operation")
  }
  FileHandle.standardOutput.write(try JSONSerialization.data(withJSONObject: result))
} catch {
  FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
  exit(1)
}
