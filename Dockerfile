# 未实测配方，部署时按平台日志调整。
# 平台：Quave ONE — GitHub/GitLab/Bitbucket 连接、CLI 或公开镜像部署，支持 Dockerfile Path / Dockerfile Content
# 来源：官网 quave.one、文档 docs.quave.one、条款 quave.one/terms-and-conditions（最后更新 2026-11-25），核对日期 2026-12-02
# Xray 版本：v26.10.31（任务指定示例版本。部署前核对该版本是否仍可下载）
# 架构：nginx（监听固定端口 8080，/ 返回 200 供 HTTP Probes 健康检查，$WSPATH 反代到本机 Xray）+ Xray（监听内部 10000，VLESS+WS 明文）
# 注意：Quave 不注入 $PORT。端口是创建 App 时在控制台声明的固定值，本配方用 8080，控制台 App 的 Port 必须同样填 8080，否则入口无法路由到容器。
# 注意：Quave 入口 60 秒无数据即断开 WebSocket（504），长连接须每 60 秒内发 keep-alive；入口超时不可自行修改。
# 注意：ToS §9 明确禁止 Xray/VLESS 等流量转发服务，Hobby 账号一律不允许，违规可立即暂停且不事先通知——见 README 顶部红线。
# 凭据：只用环境变量 $UUID / $WSPATH，本文件不含任何真实 UUID、路径、主机名、密码、节点链接。

FROM alpine:3.20 AS builder
RUN apk add --no-cache curl unzip ca-certificates
WORKDIR /build
RUN curl -fsSL -o Xray-linux-64.zip \
      https://github.com/XTLS/Xray-core/releases/download/v26.10.31/Xray-linux-64.zip \
 && unzip -o Xray-linux-64.zip \
 && ls -l xray geoip.dat geosite.dat

FROM alpine:3.20
RUN apk add --no-cache nginx gettext ca-certificates
COPY --from=builder /build/xray /usr/local/bin/xray
COPY --from=builder /build/geoip.dat /usr/local/share/xray/geoip.dat
COPY --from=builder /build/geosite.dat /usr/local/share/xray/geosite.dat
COPY config.json /etc/xray/config.json.template
RUN mkdir -p /run/nginx /var/log/nginx /var/lib/nginx/tmp /etc/xray

RUN cat > /etc/nginx/nginx.conf.template <<'NGINX'
user nginx;
worker_processes 1;
error_log /dev/stderr warn;
pid /run/nginx/nginx.pid;
events { worker_connections 256; }
http {
    access_log /dev/stdout;
    server {
        listen ${PORT};
        server_name _;
        location = / {
            add_header Content-Type text/plain;
            return 200 "ok\n";
        }
        location ${WSPATH} {
            proxy_pass http://127.0.0.1:10000;
            proxy_http_version 1.1;
            proxy_set_header Upgrade $http_upgrade;
            proxy_set_header Connection "upgrade";
            proxy_set_header Host $host;
            proxy_read_timeout 3600s;
            proxy_send_timeout 3600s;
        }
    }
}
NGINX

RUN cat > /entrypoint.sh <<'ENTRY'
#!/bin/sh
set -eu
: "${UUID:?缺少环境变量 UUID}"
: "${WSPATH:?缺少环境变量 WSPATH}"
# Quave 不注入 $PORT：端口是创建 App 时声明的固定值，本配方用 8080，
# 控制台 App 的 Port 必须同样填 8080。环境变量 PORT 如有设置则优先采用。
PORT="${PORT:-8080}"
case "$WSPATH" in /*) ;; *) WSPATH="/$WSPATH" ;; esac
export PORT WSPATH UUID
# config.json 模板中的 ${PORT} 由 envsubst 生成：此处先以内部端口 10000 生成 Xray 配置，
# nginx 对外监听 8080（与控制台声明的 App 端口一致）。
PORT=10000 envsubst '${PORT}' < /etc/xray/config.json.template > /etc/xray/config.json
sed -i "s|<UUID>|${UUID}|g; s|<WSPATH>|${WSPATH}|g" /etc/xray/config.json
envsubst '${PORT} ${WSPATH}' < /etc/nginx/nginx.conf.template > /etc/nginx/nginx.conf
/usr/local/bin/xray run -c /etc/xray/config.json &
exec nginx -g 'daemon off;'
ENTRY
RUN chmod +x /entrypoint.sh /usr/local/bin/xray
EXPOSE 8080
CMD ["/entrypoint.sh"]
