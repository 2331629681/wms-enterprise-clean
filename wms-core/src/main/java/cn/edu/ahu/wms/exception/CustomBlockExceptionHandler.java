package cn.edu.ahu.wms.exception;

import java.io.IOException;
import java.lang.reflect.UndeclaredThrowableException;

import com.alibaba.csp.sentinel.adapter.spring.webmvc.callback.BlockExceptionHandler;
import com.alibaba.csp.sentinel.slots.block.BlockException;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.servlet.http.HttpServletResponse;
import org.springframework.web.bind.annotation.ControllerAdvice;
import org.springframework.web.bind.annotation.ExceptionHandler;

/**
 * Returns a consistent JSON response when Sentinel blocks an HTTP request.
 */
@ControllerAdvice
public class CustomBlockExceptionHandler implements BlockExceptionHandler {

    @Override
    public void handle(HttpServletRequest request, HttpServletResponse response,
                       BlockException exception) throws IOException {
        writeBlockedResponse(response);
    }

    /**
     * Handles BlockException wrapped by the SentinelResource AspectJ interceptor.
     */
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