//! Autorización por dominio. Denegar por defecto.
//!
//! La matriz es deliberadamente pequeña: solo el escritorio principal
//! (Personal) y los servicios del anfitrión ajustan el hardware. Gaming puede
//! leer telemetría y elegir perfil mientras juega. El resto no toca nada.

use crate::protocol::{example_params, Operation, OPERATION_NAMES};
use genesis_common::Domain;

/// Operaciones que puede invocar un dominio (para `GetCapabilities`).
pub fn allowed_names(domain: Domain) -> Vec<&'static str> {
    OPERATION_NAMES
        .into_iter()
        .filter(|n| {
            Operation::parse(n, example_params(n))
                .map(|op| allowed(domain, &op))
                .unwrap_or(false)
        })
        .collect()
}

pub fn allowed(domain: Domain, op: &Operation) -> bool {
    use Operation::*;
    let read_telemetry = matches!(
        op,
        GetCapabilities
            | GetPowerProfile
            | GetGpuState
            | GetTransition(_)
            | GetBatteryStatus
            | GetFanTelemetry
            | GetTemperatures
            | GetPowerConsumption
    );
    match domain {
        Domain::Management | Domain::Personal => true,
        Domain::Gaming => read_telemetry || matches!(op, SetPowerProfile(_)),
        // Work ve la batería para avisar antes de compilar con poca carga; nada más.
        Domain::Work => matches!(op, GetCapabilities | GetBatteryStatus),
        Domain::Ai | Domain::Disposable | Domain::Vault => false,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::protocol::{ParseError, OPERATION_NAMES};
    use serde_json::json;

    fn sample(name: &str) -> Operation {
        let params = match name {
            "SetPowerProfile" | "GetFanCurves" | "ResetFanCurves" | "GetPowerLimits" => {
                json!({"profile": "silent"})
            }
            "RequestGpuTransition" => json!({"target": "eco"}),
            "GetTransition" => json!({"transition_id": "x"}),
            "SetChargeLimit" => json!({"percent": 80}),
            "SetFanCurve" => json!({"profile": "silent", "fan": "cpu", "points": []}),
            "SetPowerLimits" => json!({"profile": "silent", "spl_w": 10}),
            "SetDisplayMode" => json!({"refresh_hz": 60}),
            "SetKeyboardBacklight" => json!({"level": 1}),
            "SetAutoPolicy" => {
                json!({"on_battery": {"profile": "silent", "gpu": "eco"}, "on_ac": {"profile": "silent", "gpu": "eco"}})
            }
            _ => serde_json::Value::Null,
        };
        Operation::parse(name, params)
            .map_err(|e: ParseError| format!("{e:?}"))
            .unwrap()
    }

    #[test]
    fn untrusted_domains_get_nothing() {
        for name in OPERATION_NAMES {
            let op = sample(name);
            for d in [Domain::Ai, Domain::Disposable, Domain::Vault] {
                assert!(!allowed(d, &op), "{d} no debería poder {name}");
            }
        }
    }

    #[test]
    fn gaming_cannot_write_hardware() {
        for name in [
            "SetFanCurve",
            "SetPowerLimits",
            "SetChargeLimit",
            "RequestGpuTransition",
            "SetAutoPolicy",
        ] {
            assert!(!allowed(Domain::Gaming, &sample(name)), "{name}");
        }
        assert!(allowed(Domain::Gaming, &sample("SetPowerProfile")));
        assert!(allowed(Domain::Gaming, &sample("GetTemperatures")));
    }

    #[test]
    fn personal_controls_everything() {
        for name in OPERATION_NAMES {
            assert!(allowed(Domain::Personal, &sample(name)), "{name}");
        }
    }

    #[test]
    fn work_only_reads_battery() {
        assert!(allowed(Domain::Work, &sample("GetBatteryStatus")));
        assert!(!allowed(Domain::Work, &sample("GetTemperatures")));
        assert!(!allowed(Domain::Work, &sample("SetPowerProfile")));
    }
}
