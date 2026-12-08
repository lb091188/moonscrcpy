// MoonScrcpy 会话 stub：POSIX socket 收流 + libavcodec 解 H.264 + BGRA 双缓冲。
//
// 为什么线程放 C：发布版 native-gui 没有外部事件循环的 step_no_wait，
// core/async 接不进 GUI；这里用一条 pthread 阻塞收流，MoonBit 侧用窗口
// 定时器轮询最新帧，代码路径短、也不占 UI 线程。
//
// 协议（scrcpy 3.3.3，见 Streamer.java / DesktopConnection.java）：
//   connect video → connect control → 1B dummy → 64B 设备名 →
//   12B 编码信息(h264 + w + h) → 每包 12B 头(8B pts/flags + 4B 长度) + 数据

#include <arpa/inet.h>
#include <errno.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <unistd.h>

#include <libavcodec/avcodec.h>
#include <libavutil/imgutils.h>
#include <libswscale/swscale.h>

#include "moonbit.h"

#define MS_MAX_PACKET (8 * 1024 * 1024)

typedef struct {
    pthread_mutex_t lock;
    uint8_t *buf;
    int cap;
    int w, h;
    int fresh; // 有新帧未取
    char device[64];
    char err[256];
} MsFrame;

typedef struct {
    int video;
    int control;
    volatile int stop;
    volatile int state; // 0 connecting 1 streaming -1 error 2 closed
    pthread_t th;
    MsFrame frame;
    // 解码器（只在线程里用）
    AVCodecContext *ctx;
    AVFrame *avframe;
    AVPacket *pkt;
    struct SwsContext *sws;
    int src_w, src_h, src_fmt;
    int max_w;
} MsSession;

typedef struct {
    pthread_mutex_t lock;
    int fd;
} MsCtrl;

// ---------- 基础 IO ----------

static int write_full(int fd, const uint8_t *p, int n) {
    int off = 0;
    while (off < n) {
        ssize_t k = send(fd, p + off, n - off, MSG_NOSIGNAL);
        if (k <= 0) {
            return -1;
        }
        off += (int)k;
    }
    return 0;
}

static int read_full(int fd, uint8_t *p, int n) {
    int off = 0;
    while (off < n) {
        ssize_t k = recv(fd, p + off, n - off, 0);
        if (k <= 0) {
            return -1;
        }
        off += (int)k;
    }
    return 0;
}

static int connect_tcp(int port) {
    int fd = socket(AF_INET, SOCK_STREAM, 0);
    if (fd < 0) {
        return -1;
    }
    struct sockaddr_in a;
    memset(&a, 0, sizeof(a));
    a.sin_family = AF_INET;
    a.sin_port = htons((uint16_t)port);
    a.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    if (connect(fd, (struct sockaddr *)&a, sizeof(a)) < 0) {
        close(fd);
        return -1;
    }
    int one = 1;
    setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &one, sizeof(one));
    return fd;
}

static uint32_t be32(const uint8_t *p) {
    return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) |
           ((uint32_t)p[2] << 8) | (uint32_t)p[3];
}

// ---------- 解码 ----------

static int dec_init(MsSession *s) {
    const AVCodec *codec = avcodec_find_decoder(AV_CODEC_ID_H264);
    if (!codec) {
        snprintf(s->frame.err, sizeof(s->frame.err), "没有 H.264 解码器");
        return -1;
    }
    s->ctx = avcodec_alloc_context3(codec);
    s->avframe = av_frame_alloc();
    s->pkt = av_packet_alloc();
    if (!s->ctx || !s->avframe || !s->pkt) {
        snprintf(s->frame.err, sizeof(s->frame.err), "解码器分配失败");
        return -1;
    }
    s->ctx->thread_count = 1;
    s->ctx->flags |= AV_CODEC_FLAG_LOW_DELAY;
    s->ctx->flags2 |= AV_CODEC_FLAG2_FAST;
    if (avcodec_open2(s->ctx, codec, NULL) < 0) {
        snprintf(s->frame.err, sizeof(s->frame.err), "H.264 解码器打开失败");
        return -1;
    }
    return 0;
}

static void dec_close(MsSession *s) {
    if (s->sws) {
        sws_freeContext(s->sws);
        s->sws = NULL;
    }
    if (s->ctx) {
        avcodec_free_context(&s->ctx);
    }
    if (s->avframe) {
        av_frame_free(&s->avframe);
    }
    if (s->pkt) {
        av_packet_free(&s->pkt);
    }
}

static void publish_frame(MsSession *s, AVFrame *f) {
    int w = f->width;
    int h = f->height;
    int ow = w, oh = h;
    if (s->max_w > 0 && w > s->max_w) {
        ow = s->max_w;
        oh = (int)((int64_t)h * ow / w);
    }
    ow &= ~1;
    oh &= ~1;
    if (ow <= 0 || oh <= 0) {
        return;
    }
    if (!s->sws || s->src_w != w || s->src_h != h || s->src_fmt != f->format) {
        if (s->sws) {
            sws_freeContext(s->sws);
        }
        s->sws = sws_getContext(w, h, (enum AVPixelFormat)f->format, ow, oh,
                                AV_PIX_FMT_BGRA, SWS_FAST_BILINEAR, NULL, NULL, NULL);
        s->src_w = w;
        s->src_h = h;
        s->src_fmt = f->format;
        if (!s->sws) {
            return;
        }
    }
    int need = ow * oh * 4;
    pthread_mutex_lock(&s->frame.lock);
    if (s->frame.cap < need) {
        uint8_t *nb = (uint8_t *)realloc(s->frame.buf, need);
        if (!nb) {
            pthread_mutex_unlock(&s->frame.lock);
            return;
        }
        s->frame.buf = nb;
        s->frame.cap = need;
    }
    uint8_t *dst[4] = { s->frame.buf, NULL, NULL, NULL };
    int stride[4] = { ow * 4, 0, 0, 0 };
    sws_scale(s->sws, (const uint8_t *const *)f->data, f->linesize, 0, h, dst, stride);
    s->frame.w = ow;
    s->frame.h = oh;
    s->frame.fresh = 1;
    pthread_mutex_unlock(&s->frame.lock);
}

// 一包数据喂进去，把所有解出来的帧里最新的那帧转出（旧帧丢掉压延迟）。
static void feed_packet(MsSession *s, const uint8_t *data, int size, int64_t pts) {
    av_packet_unref(s->pkt);
    s->pkt->data = (uint8_t *)data;
    s->pkt->size = size;
    s->pkt->pts = pts;
    s->pkt->dts = pts;
    int ret = avcodec_send_packet(s->ctx, s->pkt);
    s->pkt->data = NULL;
    s->pkt->size = 0;
    if (ret < 0 && ret != AVERROR(EAGAIN)) {
        return;
    }
    AVFrame *last = NULL;
    for (;;) {
        ret = avcodec_receive_frame(s->ctx, s->avframe);
        if (ret == AVERROR(EAGAIN) || ret == AVERROR_EOF) {
            break;
        }
        if (ret < 0) {
            return;
        }
        if (!last) {
            last = av_frame_alloc();
        }
        av_frame_unref(last);
        av_frame_move_ref(last, s->avframe);
    }
    if (last) {
        publish_frame(s, last);
        av_frame_free(&last);
    }
}

// ---------- 收流线程 ----------

static void *session_thread(void *arg) {
    MsSession *s = (MsSession *)arg;
    uint8_t hdr[12];
    if (dec_init(s) < 0) {
        s->state = -1;
        return NULL;
    }
    s->state = 1;
    int64_t dropped = 0;
    while (!s->stop) {
        if (read_full(s->video, hdr, 12) < 0) {
            if (!s->stop) {
                snprintf(s->frame.err, sizeof(s->frame.err), "视频流中断");
                s->state = -1;
            }
            break;
        }
        uint64_t v = ((uint64_t)be32(hdr) << 32) | be32(hdr + 4);
        int64_t pts = (int64_t)(v & 0x3FFFFFFFFFFFFFFFULL);
        uint32_t size = be32(hdr + 8);
        if (size == 0 || size > MS_MAX_PACKET) {
            snprintf(s->frame.err, sizeof(s->frame.err), "帧长度异常：%u", size);
            s->state = -1;
            break;
        }
        uint8_t *buf = (uint8_t *)malloc(size);
        if (!buf) {
            snprintf(s->frame.err, sizeof(s->frame.err), "内存不足（帧 %u 字节）", size);
            s->state = -1;
            break;
        }
        if (read_full(s->video, buf, (int)size) < 0) {
            free(buf);
            if (!s->stop) {
                snprintf(s->frame.err, sizeof(s->frame.err), "读取帧数据失败");
                s->state = -1;
            }
            break;
        }
        feed_packet(s, buf, (int)size, pts);
        free(buf);
        dropped = 0;
        (void)dropped;
    }
    dec_close(s);
    if (s->state == 0) {
        s->state = 2;
    }
    return NULL;
}

// ---------- 对外 API ----------

// 握手一次：连 video + control，读 1B dummy / 64B 设备名 / 12B 编码信息。
// 服务端 JVM 启动要 1~2 秒，adb forward 的本地监听会先接受连接再异步失败，
// 所以必须靠读握手判「服务端真的起来了」，失败退避重试。
static int handshake_once(MsSession *s, int port) {
    int vfd = connect_tcp(port);
    if (vfd < 0) {
        return -1;
    }
    int cfd = connect_tcp(port);
    if (cfd < 0) {
        close(vfd);
        return -1;
    }
    // 握手读最多等 1 秒，避免服务端没起来时线程卡死
    struct timeval tv;
    tv.tv_sec = 1;
    tv.tv_usec = 0;
    setsockopt(vfd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
    uint8_t dummy = 0;
    uint8_t meta[64];
    uint8_t codec[12];
    int ok = read_full(vfd, &dummy, 1) == 0 &&
             read_full(vfd, meta, 64) == 0 &&
             read_full(vfd, codec, 12) == 0;
    tv.tv_sec = 0;
    tv.tv_usec = 0;
    setsockopt(vfd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
    if (!ok) {
        close(vfd);
        close(cfd);
        return -1;
    }
    int i;
    for (i = 0; i < 63 && meta[i]; i++) {
        s->frame.device[i] = (char)meta[i];
    }
    s->frame.device[i] = 0;
    s->video = vfd;
    s->control = cfd;
    return 0;
}

MsSession *ms_start(int32_t port, int32_t max_w) {
    MsSession *s = (MsSession *)calloc(1, sizeof(MsSession));
    if (!s) {
        return NULL;
    }
    pthread_mutex_init(&s->frame.lock, NULL);
    s->video = -1;
    s->control = -1;
    s->max_w = max_w;
    s->state = 0;
    int attempts = 0;
    while (attempts < 40) {
        if (s->stop) {
            break;
        }
        if (handshake_once(s, port) == 0) {
            break;
        }
        attempts++;
        usleep(150 * 1000);
    }
    if (s->video < 0) {
        snprintf(s->frame.err, sizeof(s->frame.err), "等待服务端握手超时（安卓端 app_process 未起来？）");
        s->state = -1;
        return s;
    }
    // 线程只读 video；control 归主线程发消息，两条 fd 互不干扰
    if (pthread_create(&s->th, NULL, session_thread, s) != 0) {
        snprintf(s->frame.err, sizeof(s->frame.err), "收流线程创建失败");
        s->state = -1;
    }
    return s;
}

int32_t ms_state(MsSession *s) { return s ? s->state : -1; }

int32_t ms_width(MsSession *s) { return s ? s->frame.w : 0; }
int32_t ms_height(MsSession *s) { return s ? s->frame.h : 0; }

int32_t ms_err_copy(MsSession *s, uint8_t *out, int32_t cap) {
    if (!s) {
        return 0;
    }
    int n = (int)strlen(s->frame.err);
    if (n > cap) {
        n = cap;
    }
    if (n > 0) {
        memcpy(out, s->frame.err, n);
    }
    return n;
}

int32_t ms_device_copy(MsSession *s, uint8_t *out, int32_t cap) {
    if (!s) {
        return 0;
    }
    int n = (int)strlen(s->frame.device);
    if (n > cap) {
        n = cap;
    }
    if (n > 0) {
        memcpy(out, s->frame.device, n);
    }
    return n;
}

// 有新帧就整块拷走（非阻塞，锁内只做 memcpy）。
int32_t ms_latest(MsSession *s, uint8_t *out, int32_t cap) {
    if (!s) {
        return 0;
    }
    int n = 0;
    pthread_mutex_lock(&s->frame.lock);
    if (s->frame.fresh) {
        int need = s->frame.w * s->frame.h * 4;
        if (cap >= need && need > 0) {
            memcpy(out, s->frame.buf, need);
            n = need;
        }
        s->frame.fresh = 0;
    }
    pthread_mutex_unlock(&s->frame.lock);
    return n;
}

int32_t ms_send(MsSession *s, uint8_t *data, int32_t len) {
    if (!s || s->control < 0) {
        return -1;
    }
    return write_full(s->control, data, len) < 0 ? -1 : 0;
}

void ms_stop(MsSession *s) {
    if (!s) {
        return;
    }
    s->stop = 1;
    if (s->video >= 0) {
        shutdown(s->video, SHUT_RDWR);
    }
    if (s->control >= 0) {
        shutdown(s->control, SHUT_RDWR);
    }
    if (s->th) {
        pthread_join(s->th, NULL);
    }
    if (s->video >= 0) {
        close(s->video);
    }
    if (s->control >= 0) {
        close(s->control);
    }
    pthread_mutex_destroy(&s->frame.lock);
    free(s->frame.buf);
    free(s);
}

// 可执行文件绝对路径（/proc/self/exe 的 readlink 目标），给资源定位用。
int32_t ms_exe_path(uint8_t *out, int32_t cap) {
    if (out == NULL || cap <= 1) {
        return 0;
    }
    ssize_t n = readlink("/proc/self/exe", (char *)out, (size_t)(cap - 1));
    if (n <= 0) {
        return 0;
    }
    out[n] = 0;
    return (int32_t)n;
}

// 当前工作目录（给相对资源路径补绝对前缀：pr_run 的子进程 cwd 是 "/"）。
int32_t ms_cwd(uint8_t *out, int32_t cap) {
    if (out == NULL || cap <= 1) {
        return 0;
    }
    if (getcwd((char *)out, (size_t)cap) == NULL) {
        return 0;
    }
    return (int32_t)strlen((char *)out);
}
