<div align="center">

# WMS Enterprise Clean

**高并发仓储库存扣减压测工程：基于 Java 17、Spring Boot 3、Undertow、Redisson 分布式锁、Sentinel 流控与 JMeter 压测场景。**

<p>
  <a href="README.md">English</a> ·
  <a href="wms-docs/WMS_Core_源码手撕指南.md">源码手撕指南</a> ·
  <a href="#系统架构">架构图</a> ·
  <a href="#本地构建与压测">快速开始</a>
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

## 项目简介

一个聚焦**高并发库存扣减一致性与吞吐表现**的仓储后端基准工程。核心服务使用 **Undertow** 替代默认 Tomcat，结合 **Redisson 分布式锁**、**Alibaba Sentinel 限流降级**（含自定义 `CustomBlockExceptionHandler`）、**MyBatis-Plus + H2** 订单持久化，并提供可复现的 **JMeter** 压测脚本与完整源码导读。

---

## 系统架构

```mermaid
flowchart LR
    JM["JMeter 压测脚本<br/>(wms-deduct.jmx / wms-benchmark.jmx)"] --> UT["Spring Boot 3 + Undertow<br/>(/api/v1/wms)"]
    UT --> SN["Alibaba Sentinel<br/>(流控与自定义 BlockHandler)"]
    SN --> RD["Redisson 分布式锁<br/>(Redis :6379)"]
    RD --> MP["MyBatis-Plus + H2<br/>(订单落库)"]
    UT -.-> NC["可选 Nacos 注册与配置中心"]
```

### 目录结构

| 路径 | 说明 |
| :--- | :--- |
| `wms-core/` | Spring Boot 3.2.4 核心服务（控制器、限流异常处理、订单实体/Mapper、Redisson 配置） |
| `wms-ops/scripts/wms-deduct.jmx` | JMeter 并发库存扣减压测脚本 |
| `wms-ops/scripts/wms-benchmark.jmx` | JMeter 基准吞吐压测脚本 |
| `wms-ops/scripts/run-benchmark.ps1` | Windows 压测执行辅助脚本 |
| `wms-docs/WMS_Core_源码手撕指南.md` | 完整[源码手撕指南](wms-docs/WMS_Core_源码手撕指南.md) |

---

## 本地构建与压测

需要 **JDK 17**、**Maven**，并在本机 `6379` 端口运行 Redis（如需接入 Nacos，可通过环境变量 `NACOS_SERVER_ADDR`、`NACOS_NAMESPACE` 指定）：

```powershell
mvn -f wms-core/pom.xml clean package -DskipTests
java -jar wms-core/target/wms-core-1.0.0-SNAPSHOT.jar
```

默认 HTTP 端口为 `8081`，基础路径 `/api/v1/wms`：
- `ping`：验证服务可达性
- `deduct`：高并发库存扣减压测入口

## License

[MIT License](LICENSE)
