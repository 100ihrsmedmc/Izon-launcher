import Foundation

/// Run with NearbyPolicy.swift.
@main
struct NearbyPolicyTests {
    static func main() {
        let info = NearbyPolicy.discoveryInfo(name: "Steve's iPhone", motd: "Steve's world",
                                              gamePort: 25565, directHost: "192.168.1.20",
                                              directPort: 25565)
        let candidate = NearbyPolicy.candidate(serviceName: "Steve._izon-nearby._tcp", txt: info)
        precondition(candidate != nil)
        precondition(candidate?.name == "Steve's iPhone")
        precondition(candidate?.gamePort == 25565)
        precondition(candidate?.directHost == "192.168.1.20")
        precondition(candidate?.directPort == 25565)
        precondition(candidate?.detail.contains("port 25565") == true)

        precondition(NearbyPolicy.candidate(serviceName: "x", txt: ["name": "x"]) == nil)
        precondition(NearbyPolicy.candidate(serviceName: "x", txt: ["port": "0"]) == nil)
        precondition(NearbyPolicy.candidate(serviceName: "x", txt: ["port": "70000"]) == nil)
        let noDirect = NearbyPolicy.candidate(serviceName: "x", txt: ["port": "25565", "name": "x"])
        precondition(noDirect?.directHost == nil)
        precondition(noDirect?.directPort == nil)

        precondition(NearbyPolicy.method(directReachable: true) == .sameNetwork)
        precondition(NearbyPolicy.method(directReachable: false) == .peerToPeer)

        precondition(NearbyPolicy.backoff(attempt: 0) == 1)
        precondition(NearbyPolicy.backoff(attempt: 1) == 1)
        precondition(NearbyPolicy.backoff(attempt: 2) == 2)
        precondition(NearbyPolicy.backoff(attempt: 3) == 4)
        precondition(NearbyPolicy.backoff(attempt: 4) == 8)
        precondition(NearbyPolicy.backoff(attempt: 5) == 15)
        precondition(NearbyPolicy.backoff(attempt: 6) == 30)
        precondition(NearbyPolicy.backoff(attempt: 99) == 30)

        precondition(NearbyPolicy.isValidPort(25565))
        precondition(!NearbyPolicy.isValidPort(0))
        precondition(!NearbyPolicy.isValidPort(65_536))
        precondition(NearbyPolicy.loopback(25565) == "127.0.0.1:25565")

        precondition(NearbyPolicy.stateText(connected: true, connecting: false, attempt: 0, lastError: nil) == "Connected")
        precondition(NearbyPolicy.stateText(connected: false, connecting: true, attempt: 2, lastError: nil).contains("try 2"))
        precondition(NearbyPolicy.stateText(connected: false, connecting: false, attempt: 0, lastError: "Host unreachable") == "Host unreachable")
        precondition(NearbyPolicy.stateText(connected: false, connecting: false, attempt: 0, lastError: nil) == "Not connected")

        // The listener and the browser exchange TXT records through Bonjour's length-prefixed
        // format; a round trip must keep the keys a guest needs.
        let txt = ["name": "Ludovic", "port": "25565", "protocol": "777", "version": "26.3"]
        let decoded = NearbyPolicy.decodeTXT(NearbyPolicy.encodeTXT(txt))
        precondition(decoded == txt)

        print("Nearby policy tests passed")
    }
}
