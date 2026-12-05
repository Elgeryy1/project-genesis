//! Protección contra abuso: limitación de frecuencia por dominio y clase de
//! operación, y caché de idempotencia por identificador de operación.

use crate::protocol::{OpClass, ResponseEnvelope};
use genesis_common::Domain;
use std::collections::{HashMap, VecDeque};

/// Cubo de fichas con reloj inyectado (milisegundos monótonos).
#[derive(Debug, Clone)]
struct Bucket {
    tokens: f64,
    last_ms: u64,
}

#[derive(Debug, Clone, Copy)]
pub struct Rate {
    pub burst: f64,
    pub per_second: f64,
}

pub fn default_rate(class: OpClass) -> Rate {
    match class {
        OpClass::Read => Rate {
            burst: 40.0,
            per_second: 20.0,
        },
        OpClass::Write => Rate {
            burst: 10.0,
            per_second: 1.0,
        },
        // Las transiciones de GPU son caras y no deben oscilar.
        OpClass::Gpu => Rate {
            burst: 2.0,
            per_second: 1.0 / 15.0,
        },
    }
}

#[derive(Debug, Default)]
pub struct RateLimiter {
    buckets: HashMap<(Domain, String, OpClassKey), Bucket>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
enum OpClassKey {
    Read,
    Write,
    Gpu,
}

impl From<OpClass> for OpClassKey {
    fn from(c: OpClass) -> Self {
        match c {
            OpClass::Read => OpClassKey::Read,
            OpClass::Write => OpClassKey::Write,
            OpClass::Gpu => OpClassKey::Gpu,
        }
    }
}

impl RateLimiter {
    /// `Ok(())` si se admite; `Err(ms)` con la espera sugerida si no.
    pub fn check(
        &mut self,
        domain: Domain,
        instance: &str,
        class: OpClass,
        now_ms: u64,
    ) -> Result<(), u64> {
        let rate = default_rate(class);
        let b = self
            .buckets
            .entry((domain, instance.to_owned(), class.into()))
            .or_insert(Bucket {
                tokens: rate.burst,
                last_ms: now_ms,
            });
        let elapsed = now_ms.saturating_sub(b.last_ms) as f64 / 1000.0;
        b.tokens = (b.tokens + elapsed * rate.per_second).min(rate.burst);
        b.last_ms = now_ms;
        if b.tokens >= 1.0 {
            b.tokens -= 1.0;
            Ok(())
        } else {
            let wait = ((1.0 - b.tokens) / rate.per_second * 1000.0).ceil() as u64;
            Err(wait.max(1))
        }
    }
}

/// Respuestas ya dadas, por (instancia, arranque, id). Reenviar la misma
/// petición devuelve la misma respuesta sin repetir el efecto; reutilizar un id
/// con otro contenido es un error.
#[derive(Debug)]
pub struct IdempotencyCache {
    capacity: usize,
    ttl_ms: u64,
    order: VecDeque<Key>,
    entries: HashMap<Key, Entry>,
}

type Key = (Domain, String, u64, String);

#[derive(Debug, Clone)]
struct Entry {
    request_digest: u64,
    response: ResponseEnvelope,
    at_ms: u64,
}

pub enum Lookup {
    Miss,
    Replay(ResponseEnvelope),
    Conflict,
}

impl IdempotencyCache {
    pub fn new(capacity: usize, ttl_ms: u64) -> Self {
        Self {
            capacity,
            ttl_ms,
            order: VecDeque::new(),
            entries: HashMap::new(),
        }
    }

    pub fn lookup(&mut self, key: &Key, digest: u64, now_ms: u64) -> Lookup {
        match self.entries.get(key) {
            Some(e) if now_ms.saturating_sub(e.at_ms) <= self.ttl_ms => {
                if e.request_digest == digest {
                    Lookup::Replay(e.response.clone())
                } else {
                    Lookup::Conflict
                }
            }
            _ => Lookup::Miss,
        }
    }

    pub fn store(&mut self, key: Key, digest: u64, response: ResponseEnvelope, now_ms: u64) {
        if !self.entries.contains_key(&key) {
            self.order.push_back(key.clone());
        }
        self.entries.insert(
            key,
            Entry {
                request_digest: digest,
                response,
                at_ms: now_ms,
            },
        );
        while self.order.len() > self.capacity {
            if let Some(old) = self.order.pop_front() {
                self.entries.remove(&old);
            }
        }
    }
}

/// Huella estable de una petición (FNV-1a de 64 bits sobre el JSON canónico).
pub fn digest(op: &str, params: &serde_json::Value) -> u64 {
    let canonical = format!("{op}\u{0}{}", canonical_json(params));
    let mut h: u64 = 0xcbf29ce484222325;
    for b in canonical.bytes() {
        h ^= b as u64;
        h = h.wrapping_mul(0x100000001b3);
    }
    h
}

fn canonical_json(v: &serde_json::Value) -> String {
    use serde_json::Value;
    match v {
        Value::Object(m) => {
            let mut keys: Vec<_> = m.keys().collect();
            keys.sort();
            let parts: Vec<String> = keys
                .into_iter()
                .map(|k| {
                    format!(
                        "{}:{}",
                        serde_json::to_string(k).unwrap(),
                        canonical_json(&m[k])
                    )
                })
                .collect();
            format!("{{{}}}", parts.join(","))
        }
        Value::Array(a) => format!(
            "[{}]",
            a.iter().map(canonical_json).collect::<Vec<_>>().join(",")
        ),
        other => other.to_string(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn writes_are_throttled_and_recover() {
        let mut rl = RateLimiter::default();
        for _ in 0..10 {
            rl.check(Domain::Personal, "p", OpClass::Write, 0).unwrap();
        }
        let wait = rl
            .check(Domain::Personal, "p", OpClass::Write, 0)
            .unwrap_err();
        assert!((900..=1000).contains(&wait), "{wait}");
        rl.check(Domain::Personal, "p", OpClass::Write, 1000)
            .unwrap();
        // Otro dominio tiene su propio cubo.
        rl.check(Domain::Gaming, "g", OpClass::Write, 0).unwrap();
    }

    #[test]
    fn gpu_transitions_are_scarce() {
        let mut rl = RateLimiter::default();
        rl.check(Domain::Personal, "p", OpClass::Gpu, 0).unwrap();
        rl.check(Domain::Personal, "p", OpClass::Gpu, 0).unwrap();
        assert!(rl.check(Domain::Personal, "p", OpClass::Gpu, 1000).is_err());
        rl.check(Domain::Personal, "p", OpClass::Gpu, 16_000)
            .unwrap();
    }

    #[test]
    fn digest_ignores_key_order() {
        assert_eq!(
            digest("A", &json!({"a": 1, "b": [1, {"c": 2, "d": 3}]})),
            digest("A", &json!({"b": [1, {"d": 3, "c": 2}], "a": 1}))
        );
        assert_ne!(digest("A", &json!({"a": 1})), digest("B", &json!({"a": 1})));
        assert_ne!(digest("A", &json!({"a": 1})), digest("A", &json!({"a": 2})));
    }

    #[test]
    fn idempotency_replays_conflicts_and_evicts() {
        let mut c = IdempotencyCache::new(2, 1000);
        let k = |id: &str| (Domain::Personal, "p".to_string(), 1u64, id.to_string());
        let r = ResponseEnvelope::ok("a".into(), json!({}));
        assert!(matches!(c.lookup(&k("a"), 1, 0), Lookup::Miss));
        c.store(k("a"), 1, r.clone(), 0);
        assert!(matches!(c.lookup(&k("a"), 1, 10), Lookup::Replay(_)));
        assert!(matches!(c.lookup(&k("a"), 2, 10), Lookup::Conflict));
        assert!(
            matches!(c.lookup(&k("a"), 1, 5000), Lookup::Miss),
            "caducado"
        );
        c.store(k("b"), 1, r.clone(), 0);
        c.store(k("c"), 1, r, 0);
        assert!(
            matches!(c.lookup(&k("a"), 1, 0), Lookup::Miss),
            "expulsado por capacidad"
        );
    }
}
