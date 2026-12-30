<!-- SPDX-FileCopyrightText: Sudo Apt Holdings LLC -->
<!-- SPDX-License-Identifier: Apache-2.0 -->
# Cryptographic inventory

Every cryptographic capability Trinity uses, the module that calls it, and what is underneath.

**Read the certificate column carefully.** Trinity implements no cryptography of its own. Every
primitive is OTP's `:crypto`, which calls the OpenSSL the host provides. A CMVP certificate belongs
to that provider, on that host, not to this software. **Anything not established from a document is
`UNKNOWN` and stays `UNKNOWN`.**

## The table

| Capability | Trinity module | Underlying | CMVP cert | Notes |
|---|---|---|---|---|
| Receipt signing, default | `lib/trinity/receipts/signer/ed25519.ex` | `:crypto.sign(:eddsa, :none, …, :ed25519)`, line 21 | **UNKNOWN** | Ed25519, RFC 8032. `available?/0` line 14 returns false when `:crypto.info_fips() == :enabled`, so it is not selected in FIPS mode |
| Receipt signing, FIPS mode | `lib/trinity/receipts/signer/p384.ex` | `:crypto.sign(:ecdsa, :sha384, …, :secp384r1)`, line 25 | **UNKNOWN** | ECDSA P-384 with SHA-384. Selected when the mode is enabled. Since slice 140 its DER signature is carried as ESP384's 96-byte `r \|\| s` (`lib/trinity/n6/ec2.ex`) |
| Receipt signing, opt-in | `lib/trinity/receipts/signer/mldsa87.ex` | `:crypto` ML-DSA-87, FIPS 204 | **UNKNOWN** | Never the default. `available?/0` asks the runtime by its signer check (`Trinity.Crypto.Preflight.signer/1`, slice 143): published verify cases, ACVP's keyGen case and a signature made with a published test key, with no key generated; it was slice 137's six steps before, and a `:crypto.supports/1` lookup before those, which never holds in FIPS mode |
| ML-DSA-87 verifier check at boot (slice 143) | `lib/trinity/crypto/preflight.ex`, `lib/trinity/crypto/boot_check.ex` | `:crypto.verify(:mldsa87, :none, …)` over nine published cases | Not applicable | Defence in depth, never FIPS evidence. On `nss` the boot also asserts the FIPS provider's build string (`fips_provider_buildinfo`) against CMVP #5523's security policy |
| Receipt hashing, v2 and v3 rows | `lib/trinity/receipts/envelope.ex:36` | `:crypto.hash(:sha256, …)` | **UNKNOWN** | Over the DSSE pre-authentication encoding, not the bare payload. Rows written before slice 140; still verified |
| Receipt identity and link, v4 rows (slice 140) | `lib/trinity/receipts/v4.ex` | `:crypto.hash(:sha384, …)` | **UNKNOWN** | `statement_id` over the kind's `typ` and the N6 body; the link to a v3 predecessor over its PAE bytes |
| Merkle tree over a chain | `lib/trinity/receipts/merkle.ex` | `:crypto.hash(:sha256, …)` | **UNKNOWN** | RFC 6962 hashing: distinct leaf and node prefixes, odd nodes promoted not duplicated |
| Blob encryption at rest | `lib/trinity/vault.ex:180` | `:crypto.crypto_one_time_aead(:aes_256_gcm, …)` | **UNKNOWN** | Fresh 256-bit data key per blob, `docs/encryption-at-rest.md` |
| Data key wrapping | `lib/trinity/keys/local.ex:179` | `:crypto.crypto_one_time_aead(:aes_256_gcm, …)` | **UNKNOWN** | The key encryption key wraps the data key beside the ciphertext |
| Key derivation from a passphrase | `lib/trinity/keys/local.ex:280` | `:crypto.pbkdf2_hmac(:sha512, …)`, 600,000 iterations (line 57) | **UNKNOWN** | Only when `TRINITY_KEYS_PASSPHRASE` is set |
| Sub-key derivation | `lib/trinity/keys/local.ex:415` | `:crypto.mac(:hmac, :sha256, …)` | **UNKNOWN** | |
| Key id | `lib/trinity/keys/local.ex:226` | `:crypto.hash(:sha256, "trinity/key-id" <> root)` | Not applicable | An identifier, not a secret |
| MCP request state envelope | `lib/trinity/mcp/server/envelope.ex:49` | `:crypto.crypto_one_time_aead(:aes_256_gcm, …)` | **UNKNOWN** | Slice 061, key in the keys directory |
| Device identifier | `lib/trinity/receipts/clock.ex` | `:crypto.strong_rand_bytes/1` | Not applicable | Random, names nothing about the host |
| JWK thumbprint | `lib/trinity/receipts/signer.ex` | `:crypto.hash(:sha256, …)` | Not applicable | RFC 7638 |
| Canonical JSON | `lib/trinity/receipts/envelope.ex:15` | `Jcs.encode/1` | Not applicable | RFC 8785, not a cryptographic primitive |
| N6 statement signing (slice 138) | `lib/trinity/n6/cose.ex` | `:crypto.sign(:mldsa87, :none, …)` and `:crypto.verify/5`, FIPS 204, pure, empty context | **UNKNOWN** | Over RFC 9052's ToBeSigned. Receipts v4 sign through it since slice 140. Where the runtime refuses ML-DSA-87 (FIPS mode on Red Hat's provider; OpenSSL 3.0) verification answers no trust, never a crash |
| N6 statement signing, `commercial` profile (slice 139) | `lib/trinity/n6/cose.ex` | `:crypto.sign(:eddsa, :none, …, :ed25519)` and `:crypto.verify/5` | **UNKNOWN** | Ed25519, RFC 8032 section 5.1, as COSE -19 (RFC 9864). Refused at the `nss` entry point; FIPS mode refuses it, and verification there answers no trust. Receipts v4 sign through it since slice 140 |
| N6 statement signing, `commercial` profile, FIPS mode (slice 140) | `lib/trinity/n6/cose.ex`, `lib/trinity/n6/ec2.ex` | `:crypto.sign(:ecdsa, :sha384, …, :secp384r1)` and `:crypto.verify/5` | **UNKNOWN** | ESP384, COSE -51 (RFC 9864): the 96-byte `r \|\| s` of RFC 9053 section 2.1, converted from and to the DER `:crypto` uses. Refused at the `nss` entry point. Signs and verifies in FIPS mode on the leg's provider |
| N6 key id | `lib/trinity/n6/cose.ex`, `lib/trinity/n6/ec2.ex` | `:crypto.hash(:sha384, …)` | Not applicable | RFC 9679 thumbprint over RFC 9964's AKP members (ML-DSA-87), or RFC 9053's OKP (Ed25519) or EC2 (P-384, 107 bytes, coordinates padded to 48) members |
| N6 foreign-bytes digest | `lib/trinity/n6/digest.ex` | `:crypto.hash(:sha384, …)` | **UNKNOWN** | Over bytes exactly as received, never re-encoded |
| Deterministic CBOR | `lib/trinity/n6/cbor.ex` | pure Elixir | Not applicable | RFC 8949 section 4.2.1, not a cryptographic primitive |

## Why every certificate says UNKNOWN

Because the honest answer depends on the host, and this repository cannot know it.

`docs/fips-leg.md` is the only place a certificate number appears in this tree, and it appears with
a qualification that this inventory repeats rather than softens. From `docs/fips-leg.md:53-60`:

> Red Hat's page, https://access.redhat.com/compliance/fips, read 2026-12-30, lists for Red Hat
> Enterprise Linux 9.9 the module "OpenSSL", version `3.0.7-395c1a240fbfffd8`, package
> `openssl-fips-provider-3.0.7-6.el9`, CMVP certificate #5573 (formerly #4857), status "Active".
> The image's package is `3.0.7-11.el9_8` and the version string it reports differs from the
> listed one in its build hash. Trinity does not claim they are the same binary, and does not
> claim a validation. What the leg establishes is narrower and exact: the gate and the suite run
> with OTP in FIPS mode against the FIPS provider that this distribution ships and names, with the
> algorithms the mode removes listed below. Whether a deployment's provider is a validated one is
> that deployment's question, answered from the certificate and the running binary, not from this
> file.

So: **certificate #5573 is the certificate of a Red Hat module**, cited for your convenience in
checking your own host. It is not Trinity's certificate, it does not travel with this software, and
on a different distribution it is irrelevant.

## What the FIPS leg does establish

`docs/fips-leg.md`, and the `fips` job in `.github/workflows/gate.yml`:

- The full gate and test suite run with OTP in FIPS mode, on every push, in a container built from
  `ci/fips/Containerfile`.
- The mode is entered by `ERL_AFLAGS="-crypto fips_mode true -eval application:load(crypto)"`.
- The algorithms the mode removes are listed in that document, and the signer selection responds:
  Ed25519 reports unavailable in the mode (`lib/trinity/receipts/signer/ed25519.ex:14`) and P-384 is
  selected instead.

That is a statement about behaviour under a mode. It is **not** a validation, and no part of this
repository should be cited as one.

## What an assessor should do with this page

1. Establish which OpenSSL provider your host actually loads, and its certificate, from the running
   binary. Not from this file.
2. Decide whether Ed25519 is acceptable in your boundary. If it is not, run in FIPS mode and the
   selection changes by itself.
3. Note that **key custody is not addressed by any row above.** The default is a 0600 file
   (`lib/trinity/paths.ex`), the seam for a KMS or HSM exists (`lib/trinity/keys.ex`), and **no KMS
   or HSM adapter is in the tree**.
4. Note that **ML-DSA-87 is never selected by default** and requires the linked OpenSSL to carry it.
