package cn.edu.ahu.wms.mapper;

import com.baomidou.mybatisplus.core.mapper.BaseMapper;
import cn.edu.ahu.wms.entity.WmsOrder;
import org.apache.ibatis.annotations.Mapper;

@Mapper
public interface WmsOrderMapper extends BaseMapper<WmsOrder> {
}