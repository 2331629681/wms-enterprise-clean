# WMS Enterprise Clean

一个仓储系统后端示例，适合观察并发库存扣减。核心服务使用 Java 17、Spring Boot、Redisson、Sentinel、MyBatis-Plus 和 H2，压测场景使用 JMeter。

## 本地准备

用 JDK 17 和 Maven 构建核心服务，在本机 `6379` 端口准备 Redis。工程保留 Nacos 配置，可以用 `NACOS_SERVER_ADDR` 和 `NACOS_NAMESPACE` 指定实例。

```powershell
mvn -f wms-core/pom.xml package
```

核心服务的默认 HTTP 端口是 `8081`，基础路径是 `/api/v1/wms`。`ping` 用于验证服务可达，`deduct` 对应库存扣减场景。

- [源码导读](wms-docs/WMS_Core_源码手撕指南.md)
- [JMeter 库存扣减场景](wms-ops/scripts/wms-deduct.jmx)
- [JMeter 基准场景](wms-ops/scripts/wms-benchmark.jmx)
