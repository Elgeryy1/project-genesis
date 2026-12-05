//! Protocolo `genesis.hw/v1` (especificación: docs/HARDWARE_API.md).
//!
//! El sobre se analiza en dos pasos: primero `v`, `id`, `op` y `params` con
//! campos desconocidos prohibidos; después `params` contra el tipo exacto de
//! cada operación. Así cada fallo tiene un código de error preciso.

use genesis_common::{GpuMode, ProfileId};
use serde::{Deserialize, Serialize};
use serde_json::Value;

pub const API_VERSION: &str = "genesis.hw/v1";

#[derive(Debug, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct RequestEnvelope {
    pub v: String,
    pub id: String,
    pub op: String,
    #[serde(default)]
    pub params: Value,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, PartialOrd, Ord, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum FanId {
    Cpu,
    Gpu,
    Mid,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct CurvePoint {
    pub temp_c: u8,
    pub duty_pct: u8,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, PartialOrd, Ord, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum LimitKind {
    /// Potencia sostenida del APU (SPL / PL1).
    SplW,
    /// Potencia de ráfaga lenta (sPPT).
    SpptW,
    /// Potencia de ráfaga rápida (fPPT).
    FpptW,
    /// Dynamic Boost de NVIDIA.
    NvDynamicBoostW,
    /// Objetivo de temperatura de la dGPU.
    NvTempTargetC,
}

impl LimitKind {
    pub const ALL: [LimitKind; 5] = [
        LimitKind::SplW,
        LimitKind::SpptW,
        LimitKind::FpptW,
        LimitKind::NvDynamicBoostW,
        LimitKind::NvTempTargetC,
    ];
}

#[derive(Debug, Clone, PartialEq, Eq, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct ProfileParam {
    pub profile: ProfileId,
}

#[derive(Debug, Clone, PartialEq, Eq, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct SetFanCurve {
    pub profile: ProfileId,
    pub fan: FanId,
    pub points: Vec<CurvePoint>,
}

#[derive(Debug, Clone, PartialEq, Eq, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct SetPowerLimits {
    pub profile: ProfileId,
    #[serde(default)]
    pub spl_w: Option<u16>,
    #[serde(default)]
    pub sppt_w: Option<u16>,
    #[serde(default)]
    pub fppt_w: Option<u16>,
    #[serde(default)]
    pub nv_dynamic_boost_w: Option<u16>,
    #[serde(default)]
    pub nv_temp_target_c: Option<u16>,
}

impl SetPowerLimits {
    pub fn entries(&self) -> Vec<(LimitKind, u16)> {
        [
            (LimitKind::SplW, self.spl_w),
            (LimitKind::SpptW, self.sppt_w),
            (LimitKind::FpptW, self.fppt_w),
            (LimitKind::NvDynamicBoostW, self.nv_dynamic_boost_w),
            (LimitKind::NvTempTargetC, self.nv_temp_target_c),
        ]
        .into_iter()
        .filter_map(|(k, v)| v.map(|v| (k, v)))
        .collect()
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct SetChargeLimit {
    pub percent: u8,
}

#[derive(Debug, Clone, PartialEq, Eq, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct RequestGpuTransition {
    pub target: GpuMode,
}

#[derive(Debug, Clone, PartialEq, Eq, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct GetTransition {
    pub transition_id: String,
}

#[derive(Debug, Clone, PartialEq, Eq, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct SetKeyboardBacklight {
    pub level: u8,
}

#[derive(Debug, Clone, PartialEq, Eq, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct SetDisplayMode {
    pub refresh_hz: u16,
    #[serde(default)]
    pub overdrive: Option<bool>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct AutoTarget {
    pub profile: ProfileId,
    pub gpu: GpuMode,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct AutoPolicy {
    pub on_battery: AutoTarget,
    pub on_ac: AutoTarget,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Operation {
    GetCapabilities,
    GetPowerProfile,
    SetPowerProfile(ProfileParam),
    GetGpuState,
    RequestGpuTransition(RequestGpuTransition),
    GetTransition(GetTransition),
    GetBatteryStatus,
    SetChargeLimit(SetChargeLimit),
    GetFanTelemetry,
    GetFanCurves(ProfileParam),
    SetFanCurve(SetFanCurve),
    ResetFanCurves(ProfileParam),
    GetTemperatures,
    GetPowerConsumption,
    GetPowerLimits(ProfileParam),
    SetPowerLimits(SetPowerLimits),
    GetDisplayMode,
    SetDisplayMode(SetDisplayMode),
    SetKeyboardBacklight(SetKeyboardBacklight),
    GetAutoPolicy,
    SetAutoPolicy(AutoPolicy),
}

/// Clase de operación para la limitación de frecuencia y la auditoría.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum OpClass {
    Read,
    Write,
    Gpu,
}

/// Nombres de todas las operaciones de la v1, en el orden de la especificación.
pub const OPERATION_NAMES: [&str; 21] = [
    "GetCapabilities",
    "GetPowerProfile",
    "SetPowerProfile",
    "GetGpuState",
    "RequestGpuTransition",
    "GetTransition",
    "GetBatteryStatus",
    "SetChargeLimit",
    "GetFanTelemetry",
    "GetFanCurves",
    "SetFanCurve",
    "ResetFanCurves",
    "GetTemperatures",
    "GetPowerConsumption",
    "GetPowerLimits",
    "SetPowerLimits",
    "GetDisplayMode",
    "SetDisplayMode",
    "SetKeyboardBacklight",
    "GetAutoPolicy",
    "SetAutoPolicy",
];

/// Fallo al interpretar `op`/`params`.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum ParseError {
    UnknownOp,
    InvalidParams(String),
}

fn typed<T: for<'de> Deserialize<'de>>(params: Value) -> Result<T, ParseError> {
    serde_json::from_value(params).map_err(|e| ParseError::InvalidParams(e.to_string()))
}

fn no_params(params: &Value) -> Result<(), ParseError> {
    match params {
        Value::Null => Ok(()),
        Value::Object(m) if m.is_empty() => Ok(()),
        _ => Err(ParseError::InvalidParams(
            "esta operación no admite parámetros".into(),
        )),
    }
}

impl Operation {
    pub fn parse(op: &str, params: Value) -> Result<Self, ParseError> {
        use Operation::*;
        Ok(match op {
            "GetCapabilities" => no_params(&params).map(|_| GetCapabilities)?,
            "GetPowerProfile" => no_params(&params).map(|_| GetPowerProfile)?,
            "SetPowerProfile" => SetPowerProfile(typed(params)?),
            "GetGpuState" => no_params(&params).map(|_| GetGpuState)?,
            "RequestGpuTransition" => RequestGpuTransition(typed(params)?),
            "GetTransition" => GetTransition(typed(params)?),
            "GetBatteryStatus" => no_params(&params).map(|_| GetBatteryStatus)?,
            "SetChargeLimit" => SetChargeLimit(typed(params)?),
            "GetFanTelemetry" => no_params(&params).map(|_| GetFanTelemetry)?,
            "GetFanCurves" => GetFanCurves(typed(params)?),
            "SetFanCurve" => SetFanCurve(typed(params)?),
            "ResetFanCurves" => ResetFanCurves(typed(params)?),
            "GetTemperatures" => no_params(&params).map(|_| GetTemperatures)?,
            "GetPowerConsumption" => no_params(&params).map(|_| GetPowerConsumption)?,
            "GetPowerLimits" => GetPowerLimits(typed(params)?),
            "SetPowerLimits" => SetPowerLimits(typed(params)?),
            "GetDisplayMode" => no_params(&params).map(|_| GetDisplayMode)?,
            "SetDisplayMode" => SetDisplayMode(typed(params)?),
            "SetKeyboardBacklight" => SetKeyboardBacklight(typed(params)?),
            "GetAutoPolicy" => no_params(&params).map(|_| GetAutoPolicy)?,
            "SetAutoPolicy" => SetAutoPolicy(typed(params)?),
            _ => return Err(ParseError::UnknownOp),
        })
    }

    pub fn name(&self) -> &'static str {
        use Operation::*;
        match self {
            GetCapabilities => "GetCapabilities",
            GetPowerProfile => "GetPowerProfile",
            SetPowerProfile(_) => "SetPowerProfile",
            GetGpuState => "GetGpuState",
            RequestGpuTransition(_) => "RequestGpuTransition",
            GetTransition(_) => "GetTransition",
            GetBatteryStatus => "GetBatteryStatus",
            SetChargeLimit(_) => "SetChargeLimit",
            GetFanTelemetry => "GetFanTelemetry",
            GetFanCurves(_) => "GetFanCurves",
            SetFanCurve(_) => "SetFanCurve",
            ResetFanCurves(_) => "ResetFanCurves",
            GetTemperatures => "GetTemperatures",
            GetPowerConsumption => "GetPowerConsumption",
            GetPowerLimits(_) => "GetPowerLimits",
            SetPowerLimits(_) => "SetPowerLimits",
            GetDisplayMode => "GetDisplayMode",
            SetDisplayMode(_) => "SetDisplayMode",
            SetKeyboardBacklight(_) => "SetKeyboardBacklight",
            GetAutoPolicy => "GetAutoPolicy",
            SetAutoPolicy(_) => "SetAutoPolicy",
        }
    }

    pub fn class(&self) -> OpClass {
        use Operation::*;
        match self {
            RequestGpuTransition(_) => OpClass::Gpu,
            SetPowerProfile(_)
            | SetChargeLimit(_)
            | SetFanCurve(_)
            | ResetFanCurves(_)
            | SetPowerLimits(_)
            | SetDisplayMode(_)
            | SetKeyboardBacklight(_)
            | SetAutoPolicy(_) => OpClass::Write,
            _ => OpClass::Read,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum Status {
    Ok,
    Pending,
    Error,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum ErrorCode {
    UnsupportedVersion,
    Malformed,
    InvalidId,
    UnknownOp,
    Unauthorized,
    InvalidParams,
    OutOfRange,
    UnsupportedOnModel,
    RateLimited,
    Busy,
    NotAvailable,
    IdempotencyConflict,
    /// Falta una condición previa del modelo (p. ej. curva personalizada antes de límites).
    PreconditionFailed,
    BackendFailure,
    Internal,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct ApiError {
    pub code: ErrorCode,
    pub message: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub field: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub retry_after_ms: Option<u64>,
}

impl ApiError {
    pub fn new(code: ErrorCode, message: impl Into<String>) -> Self {
        Self {
            code,
            message: message.into(),
            field: None,
            retry_after_ms: None,
        }
    }

    pub fn field(mut self, field: impl Into<String>) -> Self {
        self.field = Some(field.into());
        self
    }

    pub fn retry_after(mut self, ms: u64) -> Self {
        self.retry_after_ms = Some(ms);
        self
    }
}

#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct ResponseEnvelope {
    pub v: &'static str,
    /// Ausente solo si la petición no tenía un identificador legible.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub id: Option<String>,
    pub status: Status,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub result: Option<Value>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub error: Option<ApiError>,
}

impl ResponseEnvelope {
    pub fn ok(id: String, result: Value) -> Self {
        Self {
            v: API_VERSION,
            id: Some(id),
            status: Status::Ok,
            result: Some(result),
            error: None,
        }
    }

    pub fn pending(id: String, result: Value) -> Self {
        Self {
            v: API_VERSION,
            id: Some(id),
            status: Status::Pending,
            result: Some(result),
            error: None,
        }
    }

    pub fn error(id: Option<String>, error: ApiError) -> Self {
        Self {
            v: API_VERSION,
            id,
            status: Status::Error,
            result: None,
            error: Some(error),
        }
    }
}

/// Parámetros de ejemplo válidos para cada operación (documentación y pruebas).
pub fn example_params(op: &str) -> Value {
    let all = serde_json::json!({
        "SetPowerProfile": {"profile": "turbo"},
        "RequestGpuTransition": {"target": "eco"},
        "GetTransition": {"transition_id": "gpu-1"},
        "SetChargeLimit": {"percent": 80},
        "GetFanCurves": {"profile": "silent"},
        "SetFanCurve": {"profile": "silent", "fan": "cpu", "points": []},
        "ResetFanCurves": {"profile": "silent"},
        "GetPowerLimits": {"profile": "balanced"},
        "SetPowerLimits": {"profile": "custom1", "spl_w": 30},
        "SetDisplayMode": {"refresh_hz": 60},
        "SetKeyboardBacklight": {"level": 1},
        "SetAutoPolicy": {"on_battery": {"profile": "silent", "gpu": "eco"}, "on_ac": {"profile": "balanced", "gpu": "standard"}}
    });
    all.get(op).cloned().unwrap_or(Value::Null)
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn every_listed_operation_parses() {
        for name in OPERATION_NAMES {
            let params = example_params(name);
            let op = Operation::parse(name, params).unwrap_or_else(|e| panic!("{name}: {e:?}"));
            assert_eq!(op.name(), name);
        }
    }

    #[test]
    fn unknown_fields_and_ops_are_rejected() {
        assert_eq!(
            Operation::parse("WriteEc", Value::Null),
            Err(ParseError::UnknownOp)
        );
        assert!(matches!(
            Operation::parse(
                "SetChargeLimit",
                json!({"percent": 80, "raw_device_id": 1179730})
            ),
            Err(ParseError::InvalidParams(_))
        ));
        assert!(matches!(
            Operation::parse("GetBatteryStatus", json!({"x": 1})),
            Err(ParseError::InvalidParams(_))
        ));
        let env: Result<RequestEnvelope, _> = serde_json::from_value(
            json!({"v": API_VERSION, "id": "a", "op": "GetGpuState", "domain": "management"}),
        );
        assert!(env.is_err(), "un invitado no puede declarar su dominio");
    }

    #[test]
    fn wrong_types_are_rejected() {
        assert!(Operation::parse("SetChargeLimit", json!({"percent": 300})).is_err());
        assert!(Operation::parse("SetChargeLimit", json!({"percent": "80"})).is_err());
        assert!(Operation::parse("SetPowerProfile", json!({"profile": "overclock"})).is_err());
    }

    /// El esquema publicado (api/hardware) y el código no pueden divergir.
    #[test]
    fn json_schema_matches_code() {
        let schema: Value = serde_json::from_str(include_str!(
            "../../../api/hardware/genesis.hw.v1.schema.json"
        ))
        .unwrap();
        let ops: Vec<&str> = schema["$defs"]["request"]["properties"]["op"]["enum"]
            .as_array()
            .unwrap()
            .iter()
            .map(|v| v.as_str().unwrap())
            .collect();
        assert_eq!(ops, OPERATION_NAMES.to_vec());
        let codes: Vec<String> = schema["$defs"]["error_code"]["enum"]
            .as_array()
            .unwrap()
            .iter()
            .map(|v| v.as_str().unwrap().to_owned())
            .collect();
        use ErrorCode::*;
        let all = [
            UnsupportedVersion,
            Malformed,
            InvalidId,
            UnknownOp,
            Unauthorized,
            InvalidParams,
            OutOfRange,
            UnsupportedOnModel,
            RateLimited,
            Busy,
            NotAvailable,
            IdempotencyConflict,
            PreconditionFailed,
            BackendFailure,
            Internal,
        ];
        let from_code: Vec<String> = all
            .iter()
            .map(|c| {
                serde_json::to_value(c)
                    .unwrap()
                    .as_str()
                    .unwrap()
                    .to_owned()
            })
            .collect();
        assert_eq!(codes, from_code);
        // Cada operación de ejemplo encaja con los campos que declara el esquema.
        for rule in schema["$defs"]["request"]["allOf"].as_array().unwrap() {
            let op = rule["if"]["properties"]["op"]["const"].as_str().unwrap();
            let declared = &rule["then"]["properties"]["params"];
            if let Some(props) = declared.get("properties").and_then(Value::as_object) {
                for k in example_params(op).as_object().unwrap().keys() {
                    assert!(props.contains_key(k), "{op}.{k} no está en el esquema");
                }
            }
        }
    }
}
