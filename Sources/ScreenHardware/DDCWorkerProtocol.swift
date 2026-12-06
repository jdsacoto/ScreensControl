import Foundation

/// One request per child. Fixed-size numeric fields and a VCP allowlist keep the
/// worker from becoming a general-purpose I2C or command-execution interface.
struct DDCWorkerRequest: Codable, Equatable {
    enum Operation: String, Codable { case supports, read, write }
    let version: Int
    let requestID: UUID
    let operation: Operation
    let displayID: UInt32
    let identity: String
    let code: UInt8?
    let value: UInt16?

    init(operation: Operation, displayID: UInt32, identity: String, code: UInt8? = nil, value: UInt16? = nil) {
        version = 1; requestID = UUID(); self.operation = operation
        self.displayID = displayID; self.identity = identity; self.code = code; self.value = value
    }

    var isValid: Bool {
        guard version == 1, identity.utf8.count == 36, UUID(uuidString: identity) != nil else { return false }
        switch operation {
        case .supports: return code == nil && value == nil
        case .read: return code.map(Self.allowedCodes.contains) == true && value == nil
        case .write:
            guard let code, Self.allowedCodes.contains(code), let value else { return false }
            // MCCS power states only. Other values could invoke vendor behavior.
            return code != 0xD6 || (1...5).contains(value)
        }
    }

    private static let allowedCodes: Set<UInt8> = [0x10, 0x12, 0x62, 0x60, 0xD6]
}

struct DDCWorkerReply: Codable, Equatable {
    let version: Int
    let requestID: UUID
    let success: Bool
    let value: DDCValue?

    init(request: DDCWorkerRequest, success: Bool, value: DDCValue? = nil) {
        version = 1; requestID = request.requestID; self.success = success; self.value = value
    }

    func isValid(for request: DDCWorkerRequest) -> Bool {
        guard version == 1, requestID == request.requestID else { return false }
        if !success { return value == nil }
        return request.operation == .read ? value != nil : value == nil
    }
}

/// Parsing and validation are separated from I/O so tests never query displays.
public enum DDCWorker {
    static let maximumMessageBytes = 2_048

    static func handle(
        _ input: Data,
        identity: (UInt32) -> String?,
        perform: (DDCWorkerRequest) -> DDCWorkerReply
    ) -> Data? {
        guard input.count <= maximumMessageBytes,
              let request = try? JSONDecoder().decode(DDCWorkerRequest.self, from: input),
              request.isValid, identity(request.displayID) == request.identity else { return nil }
        let reply = perform(request)
        guard reply.isValid(for: request),
              let data = try? JSONEncoder().encode(reply), data.count <= maximumMessageBytes else { return nil }
        return data
    }

    /// This path runs before App.main, creates no GUI, requests no permissions,
    /// and is never used recursively by the direct controller it creates.
    public static func runStandardIO() -> Int32 {
        guard let input = readBoundedStandardInput(),
              let output = handle(input, identity: DisplayIdentity.controllable, perform: { request in
                  let direct = DDCController(direct: true, expectedIdentity: request.identity)
                  switch request.operation {
                  case .supports:
                      return DDCWorkerReply(request: request, success: direct.supports(displayID: request.displayID))
                  case .read:
                      let value = direct.read(displayID: request.displayID, code: request.code!)
                      return DDCWorkerReply(request: request, success: value != nil, value: value)
                  case .write:
                      let success = direct.write(displayID: request.displayID, code: request.code!, value: request.value!)
                      return DDCWorkerReply(request: request, success: success)
                  }
              }) else { return 64 }
        do { try FileHandle.standardOutput.write(contentsOf: output); return 0 }
        catch { return 74 }
    }

    private static func readBoundedStandardInput() -> Data? {
        var input = Data()
        do {
            while let chunk = try FileHandle.standardInput.read(upToCount: maximumMessageBytes + 1 - input.count), !chunk.isEmpty {
                input.append(chunk)
                guard input.count <= maximumMessageBytes else { return nil }
            }
            return input
        } catch { return nil }
    }
}
