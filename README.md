<div align="center">

# WMS Enterprise Clean

**High-concurrency Spring Boot 3 warehouse inventory deduction benchmark powered by Redisson distributed locks, Sentinel flow control, Undertow, and JMeter.**

<p>
  <a href="README_ZH.md">简体中文</a> ·
  <a href="wms-docs/WMS_Core_源码手撕指南.md">源码导读</a> ·
  <a href="#architecture">Architecture</a> ·
  <a href="#quick-start">Quick Start</a>
</p>

<p>
  <a href="https://github.com/Daemon0228/wms-enterprise-clean/actions/workflows/ci.yml"><img src="https://github.com/Daemon0228/wms-enterprise-clean/actions/workflows/ci.yml/badge.svg" alt="CI" /></a>
  <img src="https://img.shields.io/badge/Java-17-ea580c?style=flat-square" alt="Java 17" />
  <img src="https://img.shields.io/badge/Spring_Boot-3.2.4-16a34a?style=flat-square" alt="Spring Boot 3" />
  <img src="https://img.shields.io/badge/Concurrency-Redisson_%2B_Sentinel-dc2626?style=flat-square" alt="Redisson + Sentinel" />
  <img src="https://img.shields.io/badge/License-MIT-2563eb?style=flat-square" alt="MIT License" />
</p>

</div>

---

## Overview

**WMS Enterprise Clean** is a focused backend benchmark built to observe and verify **concurrent inventory deduction correctness and throughput** under heavy load. It replaces Tomcat with **Undertow**, protects critical deduction paths with **Redisson distributed locks** and **Alibaba Sentinel** flow governance, persists orders via **MyBatis-Plus + H2**, and ships reproducible **JMeter** stress-test scenarios.

---

## Architecture

```mermaid
flowchart LR
    JM["JMeter Load Runner<br/>(wms-deduct.jmx / wms-benchmark.jmx)"] --> UT["Spring Boot 3 + Undertow<br/>(/api/v1/wms)"]
    UT --> SN["Alibaba Sentinel<br/>(Flow Control & Custom BlockHandler)"]
    SN --> RD["Redisson Distributed Lock<br/>(Redis :6379)"]
    RD --> MP["MyBatis-Plus + H2<br/>(Order Persistence)"]
    UT -.-> NC["Optional Nacos Registry/Config"]
```

### Project Layout

| Path | Description |
| :--- | :--- |
| `wms-core/` | Spring Boot 3.2.4 core service (`WmsBenchmarkController`, `CustomBlockExceptionHandler`, MyBatis-Plus mapper, Redisson config) |
| `wms-ops/scripts/wms-deduct.jmx` | JMeter concurrent inventory deduction stress test plan |
| `wms-ops/scripts/wms-benchmark.jmx` | JMeter baseline throughput benchmark plan |
| `wms-ops/scripts/run-benchmark.ps1` | PowerShell helper for executing benchmark runs |
| `wms-docs/WMS_Core_源码手撕指南.md` | Detailed Chinese source code & concurrency walkthrough |

---

## Quick Start

### Prerequisites
- JDK 17 & Maven 3.8+
- Local Redis listening on port `6379`
- Optional: Nacos server configured via `NACOS_SERVER_ADDR` and `NACOS_NAMESPACE`

### Build & Run

```bash
mvn -f wms-core/pom.xml clean package -DskipTests
java -jar wms-core/target/wms-core-1.0.0-SNAPSHOT.jar
```

Default service address: `http://localhost:8081/api/v1/wms`
- `GET /api/v1/wms/ping` — health / connectivity verification
- `POST /api/v1/wms/deduct` — concurrent inventory deduction endpoint

## License

Released under the [MIT License](LICENSE).
