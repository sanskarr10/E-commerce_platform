#!/usr/bin/env python3
"""Structural checks on rendered chart output (stdin or a file): `helm template ... | check_render.py`.

Catches the mistakes kubeconform cannot: dangling Service selectors, HPAs aimed at nothing, secret keys
the secrets script does not create, $(VAR) references used before they are defined, Ingress backends
that do not exist, gateway upstreams with no Service.
"""
import re
import sys
from pathlib import Path

import yaml

ROOT = Path(__file__).resolve().parents[3]
errors: list[str] = []


def fail(msg: str) -> None:
    errors.append(msg)


docs = [d for d in yaml.safe_load_all(open(sys.argv[1]) if len(sys.argv) > 1 else sys.stdin) if d]
by_kind: dict[str, dict[str, dict]] = {}
for d in docs:
    by_kind.setdefault(d["kind"], {})[d["metadata"]["name"]] = d

services = by_kind.get("Service", {})
deployments = by_kind.get("Deployment", {})
statefulsets = by_kind.get("StatefulSet", {})
workloads = {**deployments, **statefulsets}

# Keys the secrets script creates.
script = (ROOT / "scripts/k8s-secrets.sh").read_text()
secret_keys = set(re.findall(r"--from-(?:literal|file)=([A-Za-z0-9_.-]+)=", script))

for name, w in workloads.items():
    tpl = w["spec"]["template"]
    labels = tpl["metadata"]["labels"]
    if not all(labels.get(k) == v for k, v in w["spec"]["selector"]["matchLabels"].items()):
        fail(f"{name}: selector does not match its own pod labels")
    spec = tpl["spec"]
    if spec.get("enableServiceLinks") is not False:
        fail(f"{name}: enableServiceLinks must be false (Service env vars like MYSQL_PORT=tcp://... override app config)")
    containers = spec.get("containers", []) + spec.get("initContainers", [])
    volumes = {v["name"] for v in (spec.get("volumes") or [])} | {
        v["metadata"]["name"] for v in w["spec"].get("volumeClaimTemplates", [])
    }
    for c in containers:
        where = f"{name}/{c['name']}"
        defined: set[str] = set()
        for e in c.get("env", []):
            for ref in re.findall(r"\$\(([A-Z0-9_]+)\)", e.get("value", "")):
                if ref not in defined:
                    fail(f"{where}: ${{{ref}}} used in {e['name']} before it is defined")
            ref = e.get("valueFrom", {}).get("secretKeyRef")
            if ref and ref["key"] not in secret_keys:
                fail(f"{where}: secret key {ref['key']!r} is not created by scripts/k8s-secrets.sh")
            defined.add(e["name"])
        for m in c.get("volumeMounts", []):
            if m["name"] not in volumes:
                fail(f"{where}: mounts undefined volume {m['name']}")
        if "resources" not in c and c["name"] != "migrate":
            fail(f"{where}: no resources")
    for v in (spec.get("volumes") or []):
        if "configMap" in v and v["configMap"]["name"] not in by_kind.get("ConfigMap", {}):
            fail(f"{name}: configMap {v['configMap']['name']} missing")

for name, s in services.items():
    sel = s["spec"]["selector"]
    if not any(all(w["spec"]["template"]["metadata"]["labels"].get(k) == v for k, v in sel.items()) for w in workloads.values()):
        fail(f"Service {name}: selector matches no workload")

for name, h in by_kind.get("HorizontalPodAutoscaler", {}).items():
    ref = h["spec"]["scaleTargetRef"]
    target = deployments.get(ref["name"])
    if not target:
        fail(f"HPA {name}: target {ref['name']} missing")
    elif "replicas" in target["spec"]:
        fail(f"HPA {name}: Deployment sets replicas, which fights the autoscaler on every upgrade")
    if h["spec"]["minReplicas"] > h["spec"]["maxReplicas"]:
        fail(f"HPA {name}: min > max")
    # CPU utilisation is relative to requests: without them the HPA never works.
    for c in target["spec"]["template"]["spec"]["containers"] if target else []:
        if "cpu" not in c.get("resources", {}).get("requests", {}):
            fail(f"HPA {name}: container {c['name']} has no cpu request")

for name, p in by_kind.get("PodDisruptionBudget", {}).items():
    if not any(all(w["spec"]["template"]["metadata"]["labels"].get(k) == v for k, v in p["spec"]["selector"]["matchLabels"].items()) for w in workloads.values()):
        fail(f"PDB {name}: selects nothing")

for name, ing in by_kind.get("Ingress", {}).items():
    for rule in ing["spec"]["rules"]:
        for path in rule["http"]["paths"]:
            svc = services.get(path["backend"]["service"]["name"])
            if not svc:
                fail(f"Ingress {name}: backend {path['backend']['service']['name']} missing")
            elif path["backend"]["service"]["port"]["name"] not in [p["name"] for p in svc["spec"]["ports"]]:
                fail(f"Ingress {name}: port name not on Service")

# The gateway template routes to <svc>-service:<port>; every one must exist with that port.
tmpl = (ROOT / "deploy/helm/shop/files/gateway.conf.template").read_text()
for host, port in re.findall(r"http://([a-z]+-service)\$\{SERVICE_DNS_SUFFIX\}:(\d+)", tmpl):
    svc = services.get(host)
    if not svc:
        fail(f"gateway routes to {host}, which has no Service")
    elif port not in [str(p["port"]) for p in svc["spec"]["ports"]]:
        fail(f"gateway routes to {host}:{port}, Service exposes other ports")

# Gateway ConfigMap must be byte-identical to the source template (drift guard).
cm = by_kind.get("ConfigMap", {}).get("gateway-config")
if cm and cm["data"]["default.conf.template"].strip() != (ROOT / "gateway/nginx.conf.template").read_text().strip():
    fail("gateway-config differs from gateway/nginx.conf.template")

# Services must never expose /metrics through the gateway; keep the chart honest about it.
if "location /metrics" in tmpl or "/metrics" in re.sub(r"#.*", "", tmpl).replace("never", ""):
    fail("gateway template appears to route /metrics")

if errors:
    print("\n".join(f"FAIL {e}" for e in errors))
    sys.exit(1)
print(f"ok: {len(docs)} resources, {len(workloads)} workloads, {len(services)} services")
