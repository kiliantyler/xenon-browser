// Certificates are built with swift-certificates, which only the package links into tests.
#if SWIFT_PACKAGE
import Crypto
import Foundation
import Security
import SwiftASN1
import Testing
import X509
@testable import XenonCore

@Suite("Certificate summary")
struct CertificateSummaryTests {
    private static let issuerKey = P256.Signing.PrivateKey()
    private static let issuerName = try! DistinguishedName {
        CommonName("Xenon Test Root")
        OrganizationName("Xenon Tests")
    }

    private static func der(_ certificate: Certificate) throws -> Data {
        var serializer = DER.Serializer()
        try serializer.serialize(certificate)
        return Data(serializer.serializedBytes)
    }

    private static let notBefore = Date(timeIntervalSince1970: 1_767_225_600) // 2026-01-01
    private static let notAfter = Date(timeIntervalSince1970: 1_798_761_600) // 2027-01-01

    private static func leaf() throws -> Certificate {
        try Certificate(
            version: .v3,
            serialNumber: .init(bytes: [0x0A, 0x1B, 0x2C, 0xFF]),
            publicKey: .init(P384.Signing.PrivateKey().publicKey),
            notValidBefore: Self.notBefore,
            notValidAfter: Self.notAfter,
            issuer: Self.issuerName,
            subject: DistinguishedName { CommonName("example.test"); OrganizationName("Example Org") },
            signatureAlgorithm: .ecdsaWithSHA256,
            extensions: Certificate.Extensions {
                SubjectAlternativeNames([.dnsName("example.test"), .dnsName("www.example.test"), .ipAddress(ASN1OctetString(contentBytes: [127, 0, 0, 1]))])
            },
            issuerPrivateKey: .init(Self.issuerKey)
        )
    }

    private static func root() throws -> Certificate {
        try Certificate(
            version: .v3,
            serialNumber: .init(bytes: [0x01]),
            publicKey: .init(Self.issuerKey.publicKey),
            notValidBefore: Self.notBefore,
            notValidAfter: Date(timeIntervalSince1970: 1_893_456_000),
            issuer: Self.issuerName,
            subject: Self.issuerName,
            signatureAlgorithm: .ecdsaWithSHA256,
            extensions: Certificate.Extensions { Critical(BasicConstraints.isCertificateAuthority(maxPathLength: nil)) },
            issuerPrivateKey: .init(Self.issuerKey)
        )
    }

    @Test func leafSignedByAnIssuerReadsEveryField() throws {
        let notBefore = Self.notBefore, notAfter = Self.notAfter
        let der = try Self.der(Self.leaf())

        let summary = try #require(CertificateSummary(der: der))

        #expect(summary.subject == .init(commonName: "example.test", organization: "Example Org"))
        #expect(summary.issuer == .init(commonName: "Xenon Test Root", organization: "Xenon Tests"))
        #expect(summary.issuer.summary == "Xenon Test Root (Xenon Tests)")
        #expect(summary.notBefore == notBefore)
        #expect(summary.notAfter == notAfter)
        #expect(summary.dnsNames == ["example.test", "www.example.test"])
        #expect(summary.serialNumber == "0A:1B:2C:FF")
        #expect(summary.publicKeyAlgorithm == "ECDSA P-384")
        #expect(summary.publicKeySize == 384)
        #expect(summary.signatureAlgorithm == "ECDSA with SHA-256")
        let hex = { (digest: any Sequence<UInt8>) in digest.map { String(format: "%02X", $0) }.joined(separator: ":") }
        #expect(summary.sha256Fingerprint == hex(SHA256.hash(data: der)))
        #expect(summary.sha1Fingerprint == hex(Insecure.SHA1.hash(data: der)))
        let body = der.base64EncodedString(options: .lineLength64Characters).replacingOccurrences(of: "\r\n", with: "\n")
        #expect(summary.pem == "-----BEGIN CERTIFICATE-----\n\(body)\n-----END CERTIFICATE-----")
    }

    @Test func selfSignedIssuerWithoutSubjectAlternativeNames() throws {
        let root = try Self.root()

        let summary = try #require(CertificateSummary(der: Self.der(root)))

        #expect(summary.subject == summary.issuer)
        #expect(summary.subject.title == "Xenon Test Root")
        #expect(summary.dnsNames.isEmpty)
        #expect(summary.publicKeyAlgorithm == "ECDSA P-256")
        #expect(summary.publicKeySize == 256)
    }

    @Test func untrustedChainKeepsTheSitesCertificateFirstAndExplainsWhy() throws {
        let certificates = try [Self.leaf(), Self.root()].map {
            try #require(SecCertificateCreateWithData(nil, Self.der($0) as CFData))
        }
        var served: SecTrust?
        SecTrustCreateWithCertificates(certificates as CFArray, SecPolicyCreateSSL(true, "example.test" as CFString), &served)
        let trust = try #require(served)

        let result = try #require(ServerCertificates.evaluate(trust))

        #expect(result.chain.map(\.subject.commonName) == ["example.test", "Xenon Test Root"])
        let reason = try #require(result.trustError)
        #expect(reason.contains("Xenon Test Root"), "The system names the root it does not trust: \(reason)")
    }

    @Test(arguments: [Data(), Data("not a certificate".utf8), Data([0x30, 0x82, 0xFF, 0xFF, 0x02])])
    func malformedDERIsNil(_ der: Data) {
        #expect(CertificateSummary(der: der) == nil)
    }
}
#endif
