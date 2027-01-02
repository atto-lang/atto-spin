//! A completed response may precede its actor's post-response metrics.
//! Require the receipt for each request, even after the stop response.
use super::{http, invalid, json, Result, Value};
use std::{collections::BTreeMap, sync::Barrier, thread};

const REQUESTS: usize = 128;
const CLIENTS: usize = 16;
const WORKER_LIMIT: usize = 32;
const NAMES: [&str; 11] = [
    "http.admission_to_queue",
    "http.queue",
    "accept.ready_to_resume",
    "supervisor.prepare",
    "admission.to_dispatch",
    "routing.dispatch",
    "admission.to_claim",
    "mailbox.move_to_claim",
    "actor.prepare",
    "response.await",
    "admission.to_response_continuation",
];

#[derive(Default)]
struct Workers(BTreeMap<String, usize>);

impl Workers {
    fn record(&mut self, id: &str, reused: &str) -> Result<()> {
        if id.is_empty() || !matches!(reused, "yes" | "no") {
            return Err(invalid("invalid pooled actor identity or reuse flag"));
        }
        *self.0.entry(id.to_owned()).or_default() += usize::from(reused == "no");
        Ok(())
    }

    fn count(&self) -> Result<usize> {
        if !(1..=WORKER_LIMIT).contains(&self.0.len()) || self.0.values().any(|&n| n != 1) {
            return Err(invalid("pool overflow or invalid first-use count"));
        }
        Ok(self.0.len())
    }
}

pub(crate) fn exercise(port: u16) -> Result<[usize; 2]> {
    let start = Barrier::new(CLIENTS);
    let mut workers = [Workers::default(), Workers::default()];
    thread::scope(|scope| -> Result<()> {
        let mut clients = Vec::new();
        for offset in 0..CLIENTS {
            let start = &start;
            clients.push(scope.spawn(move || -> Result<_> {
                start.wait();
                let mut responses = Vec::new();
                for i in (offset..REQUESTS).step_by(CLIENTS) {
                    let domain = i % 2;
                    let mode = ["shared", "isolated"][domain];
                    let wire = format!("GET /{mode} HTTP/1.1\r\nHost: localhost\r\nX-Profile: yes\r\nConnection: close\r\n\r\n");
                    let r = http::exchange(port, wire.as_bytes())
                        .map_err(|e| invalid(format!("pooled request {i} /{mode}: {e}")))?;
                    if r.status != 200 || r.body != b"ok\n" || r.header("x-actor-mode") != Some(mode) {
                        return Err(invalid(format!("wrong pooled reply for {mode} request {i}")));
                    }
                    responses.push((domain, r));
                }
                Ok(responses)
            }));
        }
        for client in clients {
            for (domain, r) in client
                .join()
                .map_err(|_| invalid("pool client panicked"))??
            {
                workers[domain].record(
                    r.header("x-worker").unwrap_or(""),
                    r.header("x-reused").unwrap_or(""),
                )?;
            }
        }
        Ok(())
    })?;
    if workers[0].0.keys().any(|id| workers[1].0.contains_key(id)) {
        return Err(invalid("pooled actor crossed domains"));
    }
    Ok([workers[0].count()?, workers[1].count()?])
}

type Trace = [Option<u64>; NAMES.len()];

fn verify_trace(id: &str, trace: &Trace) -> Result<()> {
    let missing: Vec<_> = NAMES
        .into_iter()
        .zip(trace)
        .filter_map(|(name, value)| value.is_none().then_some(name))
        .collect();
    if !missing.is_empty() {
        return Err(invalid(format!(
            "pooled trace {id} missing {}",
            missing.join(", ")
        )));
    }
    let values = trace.map(Option::unwrap);
    if values[..4].iter().map(|n| u128::from(*n)).sum::<u128>() != u128::from(values[4]) {
        return Err(invalid(format!(
            "pooled trace {id} pre-dispatch timing mismatch"
        )));
    }
    Ok(())
}

pub(crate) fn receipt([shared, isolated]: [usize; 2], lines: Vec<String>) -> Result<Value> {
    let mut traces = BTreeMap::<String, Trace>::new();
    let mut counters = None;
    for (index, line) in lines.iter().enumerate() {
        if line == "SERVER_COUNTERS" && counters.replace(index + 1).is_some() {
            return Err(invalid("duplicate SERVER_COUNTERS"));
        }
        if !line.starts_with('{') {
            continue;
        }
        let event: Value = serde_json::from_str(line).map_err(|e| invalid(e.to_string()))?;
        if event["schema"] != "oreslang-otel.v1" || event["signal"] != "metric" {
            continue;
        }
        let id = event["ores_trace_id"]
            .as_str()
            .filter(|id| !id.is_empty())
            .ok_or_else(|| invalid("missing pooled trace id"))?;
        let phase = NAMES
            .iter()
            .position(|name| event["name"] == *name)
            .ok_or_else(|| invalid(format!("unexpected metric in pooled trace {id}")))?;
        let value = event["value"]
            .as_u64()
            .ok_or_else(|| invalid(format!("invalid {} in pooled trace {id}", NAMES[phase])))?;
        if traces.entry(id.to_owned()).or_default()[phase]
            .replace(value)
            .is_some()
        {
            return Err(invalid(format!(
                "duplicate {} in pooled trace {id}",
                NAMES[phase]
            )));
        }
    }
    for (id, trace) in &traces {
        verify_trace(id, trace)?;
    }
    if traces.len() != REQUESTS {
        return Err(invalid(format!(
            "expected {REQUESTS} pooled traces, got {}",
            traces.len()
        )));
    }
    let offset = counters.ok_or_else(|| invalid("missing SERVER_COUNTERS"))?;
    let mut counts = [0usize; 5];
    for (i, count) in counts.iter_mut().enumerate() {
        *count = lines
            .get(offset + i)
            .and_then(|s| s.parse().ok())
            .ok_or_else(|| invalid("invalid pooled counters"))?;
    }
    let [accepted, rejected, completed, active, peak] = counts;
    if [accepted, rejected, completed, active] != [REQUESTS + 1, 0, REQUESTS + 1, 0]
        || !(2..=accepted).contains(&peak)
    {
        return Err(invalid(format!("invalid pooled retirement {counts:?}")));
    }
    Ok(
        json!({"fixture":"profiled-pooled-server.atto","traces":traces.len(),"metrics":REQUESTS*NAMES.len(),
        "shared_workers":shared,"isolated_workers":isolated,"completed":completed,"active":active,"peak_active":peak,"result":"PASS"}),
    )
}

/// Validate one archived trial or the output of one CI invocation. The live
/// client separately validates every response, trace phase and actor identity.
pub(crate) fn verify_receipt(reader: impl std::io::Read) -> Result<Value> {
    let report: Value = serde_json::from_reader(reader).map_err(|e| invalid(e.to_string()))?;
    let count = |key: &str| {
        report[key]
            .as_u64()
            .and_then(|n| usize::try_from(n).ok())
            .unwrap_or(0)
    };
    if report["fixture"] != "profiled-pooled-server.atto"
        || report["result"] != "PASS"
        || report["traces"] != REQUESTS
        || report["metrics"] != REQUESTS * NAMES.len()
        || report["completed"] != REQUESTS + 1
        || report["active"] != 0
        || !(2..=REQUESTS + 1).contains(&count("peak_active"))
        || !(1..=WORKER_LIMIT).contains(&count("shared_workers"))
        || !(1..=WORKER_LIMIT).contains(&count("isolated_workers"))
    {
        return Err(invalid(format!("invalid pooled receipt {report}")));
    }
    Ok(report)
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn post_response_phases_cannot_disappear_at_shutdown() {
        let mut trace = [Some(1); 11];
        trace[4] = Some(4);
        verify_trace("ok", &trace).unwrap();
        trace[8..].fill(None);
        let message = verify_trace("last", &trace).unwrap_err().to_string();
        assert!(message.contains(
            "last missing actor.prepare, response.await, admission.to_response_continuation"
        ));
    }

    #[test]
    fn trace_identity_order_and_phase_counts_are_independent() {
        let mut lines = vec![
            "SERVER_COUNTERS".to_owned(),
            "129".into(),
            "0".into(),
            "129".into(),
            "0".into(),
            "8".into(),
        ];
        for phase in (0..NAMES.len()).rev() {
            for id in 0..REQUESTS {
                lines.push(json!({"schema":"oreslang-otel.v1","signal":"metric","ores_trace_id":id.to_string(),"name":NAMES[phase],"value":if phase==4 {4} else {1}}).to_string());
            }
        }
        let report = receipt([8, 8], lines.clone()).unwrap();
        assert_eq!(report["metrics"], 1408);
        let json = report.to_string();
        assert_eq!(verify_receipt(json.as_bytes()).unwrap(), report);
        for (from, to) in [
            ("129", "128"),
            ("response.await", "actor.prepare"),
            ("\"value\":4", "\"value\":5"),
            ("\"value\":1", "\"value\":-1"),
        ] {
            let mut damaged = lines.clone();
            let row = damaged.iter_mut().find(|s| s.contains(from)).unwrap();
            *row = row.replacen(from, to, 1);
            assert!(receipt([8, 8], damaged).is_err());
        }
        lines.retain(|line| !line.contains("\"ores_trace_id\":\"0\""));
        assert!(receipt([8, 8], lines).is_err());
    }

    #[test]
    fn archived_trial_requires_exactly_one_complete_pooled_receipt() {
        let report = json!({
            "fixture": "profiled-pooled-server.atto", "result": "PASS",
            "completed": 129, "active": 0, "peak_active": 2,
            "traces": 128, "metrics": 1408, "shared_workers": 1, "isolated_workers": 32
        });
        let json = report.to_string();
        assert_eq!(verify_receipt(json.as_bytes()).unwrap(), report);
        for bad in [String::new(), "{}".into(), format!("{json}\n{json}")] {
            assert!(verify_receipt(bad.as_bytes()).is_err());
        }
        for (key, wrong) in [
            ("fixture", json!("profiled-concurrent-server.atto")),
            ("result", json!("FAIL")),
            ("completed", json!(128)),
            ("active", json!(1)),
            ("peak_active", json!(1)),
            ("traces", json!(127)),
            ("metrics", json!(1407)),
            ("shared_workers", json!(33)),
            ("isolated_workers", json!(0)),
        ] {
            let mut damaged = report.clone();
            damaged.as_object_mut().unwrap().remove(key);
            assert!(
                verify_receipt(damaged.to_string().as_bytes()).is_err(),
                "{key}"
            );
            damaged[key] = wrong;
            assert!(
                verify_receipt(damaged.to_string().as_bytes()).is_err(),
                "{key}"
            );
        }
    }

    #[test]
    fn every_worker_must_have_one_first_use_regardless_of_response_order() {
        let mut w = Workers::default();
        w.record("a", "yes").unwrap();
        assert!(w.count().is_err());
        w.record("a", "no").unwrap();
        assert_eq!(w.count().unwrap(), 1);
        w.record("a", "no").unwrap();
        assert!(w.count().is_err());
        assert!(w.record("b", "unknown").is_err());
    }
}
