package com.follow.clash

import java.security.KeyStore
import java.security.MessageDigest
import java.security.cert.CertificateFactory
import java.security.cert.X509Certificate

// Reads where a CA certificate sits in Android's stores; installing into the
// system store needs root and was removed with the root module.
object SystemCaStore {
    fun locate(der: ByteArray): Map<String, Boolean> {
        val certificate = parse(der)
        val store = KeyStore.getInstance("AndroidCAStore").apply { load(null) }
        val hash = subjectHash(certificate)
        val system = generateSequence(0) { it + 1 }
            .map { store.getCertificate("system:$hash.$it") }
            .takeWhile { it != null }
            .any { it == certificate }
        return mapOf(
            "user" to (store.getCertificateAlias(certificate)?.startsWith("user:") == true),
            "system" to system,
        )
    }

    private fun parse(der: ByteArray): X509Certificate {
        return CertificateFactory.getInstance("X.509")
            .generateCertificate(der.inputStream()) as X509Certificate
    }

    // OpenSSL's X509_NAME_hash_old, which names the files of Android's stores.
    private fun subjectHash(certificate: X509Certificate): String {
        val digest = MessageDigest.getInstance("MD5")
            .digest(certificate.subjectX500Principal.encoded)
        return "%02x%02x%02x%02x".format(digest[3], digest[2], digest[1], digest[0])
    }
}
