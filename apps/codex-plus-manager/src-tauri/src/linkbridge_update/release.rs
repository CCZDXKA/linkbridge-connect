//! Only a signed LinkBridge stable release can supply metadata. URLs and the
//! platform are always derived by this binary, never accepted from the WebView.
use anyhow::{Context, Result, ensure};
use base64::{Engine, engine::general_purpose::STANDARD};
use ring::signature;
use serde::Deserialize;
use sha2::{Digest, Sha256};

const PUBLIC: &str = include_str!("public-key.txt");
const PRODUCT: &str = "com.linkbridgecloud.connect/stable/v1";
const TARGETS: [&str; 3] = ["win-x64.exe", "win-arm64.exe", "mac-universal.dmg"];
pub(super) const LIMIT: usize = 16384;

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Envelope {
    payload: String,
    signature: String,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub(super) struct Asset {
    pub name: String,
    pub size: u64,
    pub sha256: String,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub(super) struct Release {
    product: String,
    pub version: String,
    pub summary: String,
    files: [Asset; 3],
}

fn number(text: &str) -> Result<[u32; 3]> {
    let mut parts = text.split('.');
    let mut out = [0; 3];
    for item in &mut out {
        let part = parts.next().context("缺少版本号")?;
        *item = part.parse()?;
        ensure!(item.to_string() == part, "无效的版本号");
    }
    ensure!(parts.next().is_none(), "无效的版本号");
    Ok(out)
}

impl Release {
    pub fn decode(body: &[u8]) -> Result<Self> {
        Self::verify(body, &STANDARD.decode(PUBLIC.trim())?)
    }

    fn verify(body: &[u8], key: &[u8]) -> Result<Self> {
        ensure!(body.len() <= LIMIT, "清单过大");
        let signed: Envelope = serde_json::from_slice(body)?;
        let payload = STANDARD.decode(signed.payload)?;
        let sig = STANDARD.decode(signed.signature)?;
        signature::UnparsedPublicKey::new(&signature::ED25519, key)
            .verify(&payload, &sig)
            .map_err(|_| anyhow::anyhow!("无效的更新签名"))?;
        let release: Self = serde_json::from_slice(&payload)?;
        number(&release.version)?;
        ensure!(
            release.product == PRODUCT && release.summary.len() <= 4096,
            "发行渠道错误"
        );
        for (file, target) in release.files.iter().zip(TARGETS) {
            ensure!(
                file.name == format!("LinkBridge-Connect-{}-{target}", release.version)
                    && (1..=512 * 1024 * 1024).contains(&file.size)
                    && file.sha256.len() == 64
                    && file
                        .sha256
                        .bytes()
                        .all(|b| b.is_ascii_digit() || (b'a'..=b'f').contains(&b)),
                "安装包信息无效"
            );
        }
        Ok(release)
    }

    pub fn newer(&self, installed: &str) -> Result<bool> {
        Ok(number(&self.version)? > number(installed)?)
    }

    pub fn selected(&self, requested: &str, installed: &str) -> bool {
        self.version == requested && self.newer(installed).unwrap_or(false)
    }

    pub fn native(&self) -> Result<&Asset> {
        self.target(std::env::consts::OS, std::env::consts::ARCH)
    }

    fn target(&self, os: &str, arch: &str) -> Result<&Asset> {
        Ok(&self.files[match (os, arch) {
            ("windows", "x86_64") => 0,
            ("windows", "aarch64") => 1,
            ("macos", "x86_64" | "aarch64") => 2,
            _ => anyhow::bail!("当前系统暂不支持应用内更新。"),
        }])
    }
}

impl Asset {
    pub fn validate(&self, bytes: u64, hash: Sha256) -> Result<()> {
        ensure!(
            self.size == bytes && self.sha256 == format!("{:x}", hash.finalize()),
            "下载的更新文件与签名清单不符。已停止安装，请稍后重试。"
        );
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use ring::signature::{Ed25519KeyPair, KeyPair};
    use serde_json::{Value, json};

    fn sample() -> Value {
        json!({"product": PRODUCT, "version":"2.10.1","summary":"测试",
            "files": TARGETS.map(|suffix|json!({"name":format!("LinkBridge-Connect-2.10.1-{suffix}"),
            "size":3,"sha256":format!("{:x}",Sha256::digest(b"abc"))}))})
    }

    fn sign(data: Value) -> (Vec<u8>, Vec<u8>) {
        let rng = ring::rand::SystemRandom::new();
        let key =
            Ed25519KeyPair::from_pkcs8(Ed25519KeyPair::generate_pkcs8(&rng).unwrap().as_ref())
                .unwrap();
        let body = serde_json::to_vec(&data).unwrap();
        (serde_json::to_vec(&json!({"payload":STANDARD.encode(&body),"signature":STANDARD.encode(key.sign(&body))})).unwrap(),
         key.public_key().as_ref().to_vec())
    }

    #[test]
    fn signed_release_is_pinned_to_platform_version_and_hash() {
        let (body, key) = sign(sample());
        let r = Release::verify(&body, &key).unwrap();
        assert!(r.selected("2.10.1", "2.9.9"));
        for old in [
            "2.10.1",
            "3.0.0",
            "2.11.0",
            "02.0.0",
            "1",
            "1.2.0-beta",
            "v2.0.0",
        ] {
            assert!(!r.selected("2.10.1", old));
        }
        assert!(!r.selected("2.10.2", "2.1.5"));
        for (os, arch, suffix) in [
            ("windows", "x86_64", TARGETS[0]),
            ("windows", "aarch64", TARGETS[1]),
            ("macos", "aarch64", TARGETS[2]),
            ("macos", "x86_64", TARGETS[2]),
        ] {
            let asset = r.target(os, arch).unwrap();
            assert!(asset.name.ends_with(suffix));
            assert!(
                asset
                    .validate(3, Sha256::new().chain_update(b"abc"))
                    .is_ok()
            );
            assert!(
                asset
                    .validate(2, Sha256::new().chain_update(b"abc"))
                    .is_err()
            );
            assert!(
                asset
                    .validate(3, Sha256::new().chain_update(b"xyz"))
                    .is_err()
            );
        }
        assert!(r.target("windows", "x86").is_err());
        assert!(Release::decode(&body).is_err());
        let mut changed: Value = serde_json::from_slice(&body).unwrap();
        changed["payload"] = json!(STANDARD.encode(b"different"));
        assert!(Release::verify(&serde_json::to_vec(&changed).unwrap(), &key).is_err());
        assert!(Release::verify(&vec![0; LIMIT + 1], &key).is_err());
    }

    #[test]
    fn rejects_foreign_channels_and_unexpected_assets_even_when_signed() {
        for (path, value) in [
            ("/product", json!("CodexPlusPlus")),
            ("/version", json!("3.0-beta")),
            ("/files/0/name", json!("../other.exe")),
            ("/files/1/size", json!(0)),
            ("/files/2/sha256", json!("bad")),
        ] {
            let mut data = sample();
            *data.pointer_mut(path).unwrap() = value;
            let (body, key) = sign(data);
            assert!(Release::verify(&body, &key).is_err());
        }
    }
}
