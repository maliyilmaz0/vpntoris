import Foundation

struct VPNProfile: Codable, Identifiable, Hashable {
    var id: String { name }
    var name = ""
    var description = ""
    var type = "openfortivpn"
    var host = ""
    var backupGateways: String?
    var failoverThreshold: Int?
    var port = "443"
    var user = ""
    var password = ""
    var twoFactor: Bool?
    var autoReconnect: Bool?
    var connectOnLaunch: Bool?
    var routes = ""
    // Included in macOS backups; stored separately from the controller configuration.
    var routeNotes: [String: String]?
    var domains: String?
    var dnsServers: String?
    var config = ""
    var openConnectProtocol: String?
    var externalBrowser: Bool?
    var ipsec: IPSecSettings?
}

struct IPSecSettings: Codable, Hashable {
    var ikeVersion = 2
    var ikeMode = "main"
    var authMode = "eap"
    var preSharedKey = ""
    var localID = ""
    var remoteID = ""
    var modeConfig = true
    var natTraversal = true
    var forceEncap = false
    var mobike = false
    var fragmentation = "yes"
    var dpdAction = "restart"
    var dpdDelay = 30
    var dpdTimeout = 150
    var ikeLifetime = 28800
    var ikeEncryption = "aes256,aes128,aes256gcm16,aes128gcm16,chacha20poly1305"
    var ikeIntegrity = "sha256,sha384,sha512"
    var ikePRF = "prfsha256,prfsha384,prfsha512"
    var dhGroups = "14,19,20,21,31"
    var childLifetime = 3600
    var childLifetimeKB = 0
    var espEncryption = "aes256,aes128,aes256gcm16,aes128gcm16,chacha20poly1305"
    var espIntegrity = "sha256,sha384,sha512"
    var pfs = false
    var pfsGroups = "14,19,20,21,31"
    var replayWindow = 32
    var localSelectors = ""
    var remoteSelectors = ""
    var phase2Proposals: [IPSecProposal]?
}

struct IPSecProposal: Codable, Hashable { var encryption = "aes256"; var authentication = "sha256" }
