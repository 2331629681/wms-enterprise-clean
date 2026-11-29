package cn.edu.ahu.wms.controller;

import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.atomic.AtomicLong;

import com.alibaba.csp.sentinel.annotation.SentinelResource;
import com.alibaba.csp.sentinel.slots.block.RuleConstant;
import com.alibaba.csp.sentinel.slots.block.flow.FlowRule;
import com.alibaba.csp.sentinel.slots.block.flow.FlowRuleManager;
import cn.edu.ahu.wms.entity.WmsOrder;
import cn.edu.ahu.wms.mapper.WmsOrderMapper;
import jakarta.annotation.PostConstruct;
import jakarta.annotation.Resource;
import org.redisson.api.RBucket;
import org.redisson.api.RLock;
import org.redisson.api.RedissonClient;
import org.springframework.context.ApplicationContext;
import org.springframework.scheduling.annotation.Async;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

@RestController
@RequestMapping("/api/v1/wms")
public class WmsBenchmarkController {

    private final AtomicLong requestCounter = new AtomicLong();

    @Resource
    private RedissonClient redissonClient;

    @Resource
    private WmsOrderMapper wmsOrderMapper;

    @Resource
    private ApplicationContext applicationContext;

    @PostConstruct
    public void initFlowRules() {
        List<FlowRule> rules = new ArrayList<>();
        FlowRule rule = new FlowRule();
        rule.setResource("wms-seckill-resource");
        rule.setGrade(RuleConstant.FLOW_GRADE_QPS);
        rule.setCount(2);
        rules.add(rule);
        FlowRuleManager.loadRules(rules);
    }

    @PostConstruct
    public void initInventory() {
        redissonClient.getBucket("wms:inventory:1001").set(50);
    }

    @GetMapping("/ping")
    public String ping() {
        return "pong-" + requestCounter.incrementAndGet();
    }

    @GetMapping("/orderCount")
    public String getOrderCount() {
        Long count = wmsOrderMapper.selectCount(null);
        return "数据库最终订单数: " + count;
    }

    @GetMapping("/seckill")
    @SentinelResource(value = "wms-seckill-resource")
    public String seckill() {
        return "Seckill Success" + requestCounter.incrementAndGet();
    }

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

    @Async
    public void saveOrderAsync(String orderNo) {
        WmsOrder order = new WmsOrder();
        order.setOrderNo(orderNo);
        wmsOrderMapper.insert(order);
    }
}