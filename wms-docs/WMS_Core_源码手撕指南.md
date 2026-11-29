# WMS Core 源码手撕指南

> 这不是 API 目录，而是一份“拿着源码顺着执行链路走一遍”的练习册。别背结论：先猜，再看代码，再做破坏性实验。

## 0. 先把项目地图钉在墙上

本模块的关键入口和职责如下：

| 位置 | 角色 |
| --- | --- |
| `WmsCoreApplication` | Spring Boot 启动类；`@EnableAsync` 打开异步方法代理 |
| `WmsBenchmarkController` | HTTP 入口；初始化 Sentinel 规则和 Redis 库存，并执行扣减 |
| `CustomBlockExceptionHandler` | Sentinel 拦截请求后的统一 HTTP 响应出口 |
| `WmsOrderMapper` | MyBatis-Plus Mapper 接口，继承通用 CRUD |
| `WmsOrder` | 订单数据对象 |
| `schema.sql` | H2 表结构：`wms_order` |
| `application.yml` / `redisson.yml` | 8081、H2、Redis、Redisson 和 Sentinel 的配置 |

---

## 1. 核心架构全景图（Mental Model）

先用一句人话概括：**Sentinel 管“进来多少人”，Redisson 管“同一件库存谁能改”，`@Async` 管“改完库存后订单什么时候写库”。**

请求大致走成这样：

```text
100 个 HTTP 请求
        │
        ▼
Sentinel Web MVC 拦截器 / 资源规则
        │ 超过阈值 ──> CustomBlockExceptionHandler ──> HTTP 429
        │ 放行
        ▼
deduct()
        │
        ├─ Redisson RLock：Redis 分布式互斥锁，只允许一个线程读改写库存
        │
        ├─ RBucket.get/set：Redis 中读取并写回库存
        │
        └─ saveOrderAsync()：把订单写库任务扔进 Spring 异步线程池
                                      │
                                      ▼
                              MyBatis-Plus Mapper
                                      │
                                      ▼
                                  H2 wms_order
```

这里有三个容易混淆的“保护层”：

1. **Sentinel 是流量闸门，不是库存锁。** 它按资源统计 QPS，流量太猛就拒绝请求。当前代码的 `@SentinelResource("wms-seckill-resource")` 在 `seckill()` 上，规则阈值是 2 QPS；`deduct()` 当前没有这个注解，所以不要误以为 `/deduct` 自动被这条资源规则限流。
2. **Redisson 是并发互斥，不是数据库事务。** `lock:inventory:1001` 是所有实例共享的 Redis 锁名；拿到锁的请求才能完成“读库存 → 减 1 → 写库存”这一段。
3. **`@Async` 是削峰式的进程内异步，不是可靠消息队列。** 主线程扣完 Redis 后立即返回，订单插入交给另一个线程。应用正常运行且线程池没丢任务时，它很轻便；但进程崩溃、队列堆满、数据库故障时，它没有 MQ 那种持久化、确认、重试和死信能力。

因此，“零超卖”和“最终订单数正确”是两条不同的证明链：锁保护库存扣减；异步线程负责把成功扣减转换成订单记录。生产系统还要补上失败重试、幂等、事务消息或可靠 MQ。

---

## 2. 第一战：手撕 Sentinel 降级源码

### 2.1 真实代码

文件：`src/main/java/cn/edu/ahu/wms/exception/CustomBlockExceptionHandler.java`

```java
@ControllerAdvice
public class CustomBlockExceptionHandler implements BlockExceptionHandler {

    @Override
    public void handle(HttpServletRequest request, HttpServletResponse response,
                       BlockException exception) throws IOException {
        writeBlockedResponse(response);
    }

    @ExceptionHandler(UndeclaredThrowableException.class)
    public void handleWrappedBlockException(UndeclaredThrowableException exception,
                                            HttpServletRequest request,
                                            HttpServletResponse response) throws IOException {
        Throwable cause = exception;
        while (cause != null && !(cause instanceof BlockException)) {
            cause = cause.getCause();
        }
        if (cause instanceof BlockException) {
            writeBlockedResponse(response);
            return;
        }
        throw exception;
    }

    private void writeBlockedResponse(HttpServletResponse response) throws IOException {
        response.setStatus(429);
        response.setHeader("Content-Type", "application/json;charset=UTF-8");
        response.getWriter().write(
                "{\"code\":429,\"message\":\"System Busy: Flow Limited\",\"timestamp\":"
                        + System.currentTimeMillis() + "}");
    }
}
```

### 2.2 逐行拆解

- `@ControllerAdvice`：把这个类纳入 Spring MVC 的全局控制器增强体系。它不是“魔法地捕获一切异常”，而是让其中的异常处理方法有机会参与 MVC 异常解析。
- `implements BlockExceptionHandler`：这是 Sentinel Spring Web MVC 适配器认可的阻断响应契约。流控、熔断等阻断发生时，适配器可以调用 `handle(...)`。
- `handle(...)`：请求、响应和 Sentinel 的 `BlockException` 都在手里。当前实现没有区分流控、降级、系统保护，统一返回忙碌。
- `writeBlockedResponse(response)`：把响应格式收口，避免每个阻断分支各写一套 JSON。
- `@ExceptionHandler(UndeclaredThrowableException.class)`：某些 `@SentinelResource` 切面/代理链会把真正的 `BlockException` 包进包装异常。只处理外壳不够，所以代码沿着 `getCause()` 一层层向下剥。
- `while (...)`：直到找到真正的 `BlockException`。这是“异常链寻根”，不是无限循环，因为 cause 链最终会到 `null`。
- 找到后再次写 429；找不到则 `throw exception`。这句很关键：**不能把所有 `UndeclaredThrowableException` 都伪装成限流**，否则真实 bug 会被吞掉。

### 2.3 为什么是 429？为什么要字符集？

- `429 Too Many Requests` 是 HTTP 对“客户端在一段时间内发得太多”的标准语义。客户端、网关、监控系统看到 429，才知道这是可预期的流控结果，通常可以退避重试；如果返回 200，调用方可能把“系统拒绝服务”当成业务成功。
- `Content-Type: application/json` 告诉浏览器、网关和客户端：正文按 JSON 解析，而不是普通文本或 HTML。
- `charset=UTF-8` 让响应编码明确。消息里有中文时，如果服务端写 UTF-8、客户端按默认编码解码，就可能得到乱码。Spring 新版本往往能帮你处理默认编码，但这里是手写 `getWriter()`，明确写出来更稳，也让协议意图不含糊。
- 时间戳给日志和客户端一个可观测的发生时间；它不是限流算法的一部分。

### 2.4 不自定义会怎样？

依赖适配器的默认处理时，常见结果是默认文本、默认状态码或不符合团队 API 契约的响应。前端可能拿到一段不稳定的错误字符串，网关无法按统一错误码路由，压测结果也难以区分“被限流”和“服务内部 500”。更糟的是，如果异常包装处理缺失，代理链抛出的包装异常可能直接变成 500。

别把“自定义 handler”理解成能让请求成功：它只是**把拒绝说清楚**。另外，当前规则在 `initFlowRules()` 中每次启动加载，资源名是 `wms-seckill-resource`、QPS 阈值为 2。

---

## 3. 第二战：手撕 Redisson 看门狗与防超卖

### 3.1 真实 `deduct()`

```java
@GetMapping("/deduct")
public String deduct() {
    RLock lock = redissonClient.getLock("lock:inventory:1001");
    try {
        lock.lock();
        RBucket<Integer> bucket = redissonClient.getBucket("wms:inventory:1001");
        Integer stock = bucket.get();
        if (stock != null && stock > 0) {
            stock = stock - 1;
            bucket.set(stock);
            applicationContext.getBean(WmsBenchmarkController.class)
                    .saveOrderAsync(java.util.UUID.randomUUID().toString());
            return "Deduct Success. Remaining: " + stock;
        }
        return "Deduct Failed. Out of Stock.";
    } finally {
        if (lock.isHeldByCurrentThread()) {
            lock.unlock();
        }
    }
}
```

### 3.2 顺着执行流走

1. `getLock("lock:inventory:1001")` 只是拿到一个 Java 代理对象，不代表已经加锁。真正竞争发生在 `lock.lock()`。
2. `lock.lock()` 通过 Lua/Redis 命令维护可重入锁。多个 JVM、多个线程只要使用相同锁名，就会竞争同一把 Redis 锁。
3. `getBucket("wms:inventory:1001")` 得到 Redis 字符串/值对象的抽象；`get()` 读取序列化后的整数，`set()` 写回新整数。
4. 读、减、写都在锁的保护区间内。没有锁时，两个请求可能同时读到 1，随后都写 0，业务上却成功卖了两件；有锁时，第二个请求只能在第一个写完后再读到 0。
5. 库存写成功后才调用异步保存订单。订单号用 UUID，避免本次演示中不同请求自然撞号。

### 3.3 灵魂三问

#### 问一：为什么必须 `finally` 解锁？

因为库存分支里任何一步都可能抛异常：Redis 断连、序列化失败、异步调用前的运行时异常等。如果解锁只写在正常 return 前，异常路径会把锁永久留在 Redis（直到租约过期），后续请求全部排队甚至超时，形成“看起来死锁”的故障。

`finally` 不管 try 里是成功、售罄还是异常，都会执行。`isHeldByCurrentThread()` 又防止当前线程根本没拿到锁时误解锁；Redis 分布式锁必须由持有者释放，不能让别的线程替你解锁。

#### 问二：`getLock` 和 `getBucket` 在 Redis 底层做了什么？

它们本身主要是按名字构造 Redisson 对象，网络 I/O 发生在后续操作：

- `lock.lock()`：针对锁名创建/检查 Redis 锁状态，记录持有者线程标识和重入计数，并通过发布订阅/等待机制协调竞争者。
- `bucket.get()`：读取 key `wms:inventory:1001` 的值，Redisson 按配置的 codec 反序列化成 `Integer`。
- `bucket.set(stock)`：把新整数编码后写回同一个 key。

注意：`bucket.get()` 和 `bucket.set()` 单独看不是原子“扣减”。本例靠分布式锁把两个命令包在业务临界区中；更高阶的方案是 Redis Lua 原子扣减，或使用原子计数结构，再配合订单可靠投递。

#### 问三：看门狗怎么隐式生效？

代码调用的是无参数 `lock.lock()`，没有显式租约时间。Redisson 默认会使用 watchdog timeout（常见默认值是 30 秒，具体以版本/配置为准）：拿锁成功后，后台续期任务会周期性延长锁的 TTL；业务线程正常释放时续期停止并删除锁。

这解决的是“业务执行超过初始租约，锁提前过期”的问题。它**不是**死锁免疫：JVM 进程彻底死亡后，续期停止，锁才会在 TTL 到期后自动释放；如果业务线程活着但卡死，锁可能持续占有。若调用 `lock.lock(10, TimeUnit.SECONDS)` 指定 lease time，则通常走固定租约，不依赖 watchdog 自动续期。生产代码要结合超时、监控和故障演练验证，不要只相信传说。

---

## 4. 第三战：手撕 `@Async` 最终一致性

### 4.1 真实异步落盘代码

```java
// WmsCoreApplication.java
@EnableAsync
@SpringBootApplication
public class WmsCoreApplication { }

// WmsBenchmarkController.java
@Async
public void saveOrderAsync(String orderNo) {
    WmsOrder order = new WmsOrder();
    order.setOrderNo(orderNo);
    wmsOrderMapper.insert(order);
}
```

调用方没有直接 `this.saveOrderAsync(...)`，而是：

```java
applicationContext.getBean(WmsBenchmarkController.class)
        .saveOrderAsync(java.util.UUID.randomUUID().toString());
```

这是为了从 Spring 容器取出代理对象。若在同一个对象里用 `this.saveOrderAsync()`，调用绕过代理，`@Async` 很可能就不会生效，代码会在当前 HTTP 线程同步执行。

### 4.2 Spring 到底做了什么？

启动时 `@EnableAsync` 导入异步配置，Spring 扫描到 `@Async` 方法后，为 Bean 创建代理。HTTP 线程调用代理方法时，代理把目标方法封装成任务提交给 `TaskExecutor`，随后立刻返回；线程池中的工作线程再真正创建 `WmsOrder` 并调用 Mapper。

所以本例的时间线是：

```text
HTTP 线程：拿锁 → Redis 库存减一 → 提交任务 → 返回成功 → 释放锁
异步线程：                         创建 WmsOrder → mapper.insert → H2
```

`WmsOrderMapper` 的源码非常短，但继承关系很重：

```java
@Mapper
public interface WmsOrderMapper extends BaseMapper<WmsOrder> {
}
```

`@Mapper` 让 MyBatis 扫描并生成实现代理；`BaseMapper<WmsOrder>` 提供 `insert`、`selectCount` 等通用方法。实体类是普通 JavaBean：

```java
public class WmsOrder {
    private Long id;
    private String orderNo;
    private LocalDateTime createTime;
    // getter / setter
}
```

H2 的表结构是 `wms_order(id AUTO_INCREMENT, order_no NOT NULL, create_time DEFAULT CURRENT_TIMESTAMP)`。因此 `id` 和创建时间可以由数据库补齐，插入时核心只需要 `orderNo`。

### 4.3 为什么叫“平民版 MQ”，又为什么不能真当 MQ？

它具备 MQ 的一个直觉优点：把慢 I/O 从请求线程挪走，快速释放锁，吞吐更高；短时间洪峰会先在内存线程池里排队。

但差距也要刻在脑子里：

- 任务通常只在当前 JVM 内存中，进程崩溃可能丢任务；
- 没有消息确认、持久化、消费重试、死信队列；
- 数据库插入失败时，当前 `void` 方法没有向调用方反馈，也没有补偿；
- 线程池容量和拒绝策略若未显式规划，洪峰可能造成排队、拒绝或内存压力；
- Redis 已减库存而订单插入失败，会出现“扣了货但没订单”，这正是最终一致性需要补偿的地方。

本次压测在请求结束后等待 5 秒，再查 H2 的 50 条记录，是给异步线程消费时间；这证明的是当前正常运行条件下的最终落盘，不等于系统具备断电不丢单能力。

---

## 5. 破坏性实验（Break It!）

### 实验一：拔掉解锁，观察锁如何“卡住”

复制 `deduct()` 做实验，注释掉 `finally` 中的 `unlock()`，先发一个成功请求，再连续发请求。观察后续请求是否一直等待、客户端是否超时，以及 Redis 中 `lock:inventory:1001` 的 TTL 是否最终因 watchdog 停止而过期。实验结束必须重启服务或清理测试 key，别把共享 Redis 留在半死状态。

### 实验二：把 Sentinel 阈值改成 0 或 1

将 `rule.setCount(2)` 改成 `0`（也可以先试 `1`），重启后快速请求 `/api/v1/wms/seckill`。用 `curl -i` 看 HTTP 状态、`Content-Type` 和 JSON；再临时移除 `CustomBlockExceptionHandler`，对比默认响应。重点观察：`/deduct` 没有 `@SentinelResource`，不会因为这条名为 `wms-seckill-resource` 的规则自动限流。

### 实验三：绕过 Spring 代理，打碎异步效果

把 `applicationContext.getBean(WmsBenchmarkController.class).saveOrderAsync(...)` 改成 `this.saveOrderAsync(...)`，在 `saveOrderAsync` 开头打印线程名。再压测并观察 HTTP 线程是否直接做数据库插入、响应耗时是否上升。恢复代码后，再打印线程名，对比 `XNIO` 请求线程和异步执行线程。

加码：在 `saveOrderAsync` 中人为 `sleep` 或抛异常，立刻查订单数。你会亲眼看到“Redis 扣减成功”与“H2 订单存在”不是一个原子事务，这才是架构设计真正要解决的痛点。

---

## 6. 最后用五句话复盘

1. Sentinel 拒绝的是过量流量，429 是给客户端看的协议语义。
2. Redisson 锁保护的是库存读改写临界区，`RBucket` 本身不提供这段业务的原子扣减。
3. `finally` 是锁释放的生命线，watchdog 只是租约续期，不是业务正确性的替代品。
4. `@Async` 必须经过 Spring 代理，当前实现是轻量的进程内任务投递。
5. Redis 库存与 H2 订单跨了两个存储系统；要做真正可靠的防丢单，必须设计幂等、重试、补偿或可靠消息链路。