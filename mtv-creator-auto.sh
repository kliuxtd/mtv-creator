#!/bin/bash
source ~/mtv-env/bin/activate
# ==============================================
# MTV 智能合成脚本 - 完全自动化版
# 功能：将视频、音频、字幕合成为 MTV，并自动同步字幕
# 作者：kliu
# 版本：3.1 - 智能字幕时长版
# ==============================================

# ==============================================
# 用户配置区域 - 在这里修改参数即可
# ==============================================

# 1. 视频文件路径
VIDEO_PATH="${VIDEO_PATH:-/mnt/kliuxtd/videos/test.mp4}"

# 2. 音频文件路径（MP3）
AUDIO_PATH="${AUDIO_PATH:-/mnt/kliuxtd/music/test.mp3}"

# 3. 字幕文件路径（LRC 或 SRT）
SUB_PATH="${SUB_PATH:-/mnt/kliuxtd/lyrics/test.lrc}"

# 4. 输出目录
OUTPUT_DIR="${OUTPUT_DIR:-/mnt/kliuxtd/mtvs/mtv_output}"

# 5. 输出文件名（不含扩展名）
OUTPUT_NAME="${OUTPUT_NAME:-my_mtv}"

# 6. 同步方式
#    1 = 自动同步（FFsubsync）
#    2 = 手动偏移
#    3 = 中文歌词压缩
#    4 = 不处理
SYNC_MODE="${SYNC_MODE:-2}"

# 7. 手动偏移时的偏移量（秒，正数推迟，负数提前）
#    仅在 SYNC_MODE=2 时生效
MANUAL_SHIFT="${MANUAL_SHIFT:-1.0}"

# 8. 中文歌词压缩比例（默认 0.92 = 压缩8%）
#    仅在 SYNC_MODE=3 时生效
CHINESE_SCALE=0.92

# 9. 字体名称（默认文泉驿微米黑）
FONT_NAME="WenQuanYi Micro Hei"

# 10. 是否保留临时文件
#    true = 保留，false = 删除
KEEP_TEMP=false

# 11. 字幕显示间隙（毫秒）
#    下一句开始前多久隐藏当前字幕，默认300ms
SUBTITLE_GAP_MS=300

# 12. 最后一句额外显示时长（毫秒）
LAST_LINE_EXTRA_MS=5000

# ==============================================
# 脚本开始 - 以下内容不需要修改
# ==============================================

# 颜色输出（只在终端显示时使用）
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[0;33m'
BLUE='\033[0;34m'
NC='\033[0m'

# 日志函数（不带颜色）
log_info() {
    echo "[INFO] $1"
}

log_success() {
    echo "[SUCCESS] $1"
}

log_error() {
    echo "[ERROR] $1" >&2
}

log_warning() {
    echo "[WARNING] $1"
}

# 检查 FFmpeg
if ! command -v ffmpeg &> /dev/null; then
    log_error "FFmpeg 未安装，请先执行：sudo apt install ffmpeg -y"
    exit 1
fi

# 检查 FFsubsync（如果需要）
if [ $SYNC_MODE -eq 1 ]; then
    if ! command -v ffsubsync &> /dev/null; then
        log_error "FFsubsync 未安装，无法使用自动同步模式"
        log_error "请先执行：pip install ffsubsync"
        exit 1
    fi
fi

# 创建输出目录
mkdir -p "$OUTPUT_DIR"

# 显示配置信息
log_info "========== MTV 合成配置 =========="
log_info "视频文件: $VIDEO_PATH"
log_info "音频文件: $AUDIO_PATH"
log_info "字幕文件: $SUB_PATH"
log_info "输出目录: $OUTPUT_DIR"
log_info "输出文件: ${OUTPUT_NAME}.mp4"
log_info "同步方式: $SYNC_MODE"
log_info "=================================="

# 检查文件是否存在
if [ ! -f "$VIDEO_PATH" ]; then
    log_error "视频文件不存在: $VIDEO_PATH"
    exit 1
fi

if [ ! -f "$AUDIO_PATH" ]; then
    log_error "音频文件不存在: $AUDIO_PATH"
    exit 1
fi

if [ ! -f "$SUB_PATH" ]; then
    log_error "字幕文件不存在: $SUB_PATH"
    exit 1
fi

# 定义临时文件
SYNCED_SUB="$OUTPUT_DIR/temp_synced_$$.srt"
CONVERTED_SUB="$OUTPUT_DIR/temp_converted_$$.srt"
FINAL_SUB="$SUB_PATH"

# ==============================================
# LRC 转 SRT（如果需要）- 智能时长版
# ==============================================
if [[ "$SUB_PATH" == *.lrc ]]; then
    log_info "检测到 LRC 格式，正在转换为 SRT（智能时长版）..."
    
    python3 << EOF
import re
import chardet

# 检测文件编码
with open("$SUB_PATH", "rb") as f:
    raw = f.read()
    encoding = chardet.detect(raw)['encoding'] or 'utf-8'

with open("$SUB_PATH", "r", encoding=encoding) as f:
    lrc_content = f.read()

# 解析 LRC 格式 [mm:ss.xx] 歌词
pattern = r'\[(\d{2}):(\d{2})\.(\d{2})\](.*)'
subs = []
for line in lrc_content.split('\n'):
    match = re.match(pattern, line)
    if match:
        minutes = int(match.group(1))
        seconds = int(match.group(2))
        hundredths = int(match.group(3))
        text = match.group(4).strip()
        if text:
            total_ms = (minutes * 60 + seconds) * 1000 + hundredths * 10
            subs.append((total_ms, text))

# 按时间排序
subs.sort(key=lambda x: x[0])

# 写入 SRT 格式，每句歌词显示到下一句开始前
with open("$CONVERTED_SUB", "w", encoding="utf-8") as f:
    for i, (start_ms, text) in enumerate(subs):
        # 如果不是最后一句，结束时间 = 下一句开始时间 - 间隙
        if i < len(subs) - 1:
            next_start_ms = subs[i + 1][0]
            end_ms = next_start_ms - $SUBTITLE_GAP_MS
        else:
            # 最后一句，没有下一句，显示额外时长
            end_ms = start_ms + $LAST_LINE_EXTRA_MS
        
        # 确保结束时间不小于开始时间
        if end_ms <= start_ms:
            end_ms = start_ms + 3000  # 保底3秒
        
        # 格式化时间
        start_time = f"{int(start_ms/3600000):02d}:{int((start_ms%3600000)/60000):02d}:{int((start_ms%60000)/1000):02d},{start_ms%1000:03d}"
        end_time = f"{int(end_ms/3600000):02d}:{int((end_ms%3600000)/60000):02d}:{int((end_ms%60000)/1000):02d},{end_ms%1000:03d}"
        
        f.write(f"{i+1}\n{start_time} --> {end_time}\n{text}\n\n")

print("LRC 智能转换完成")
EOF

    if [ $? -eq 0 ]; then
        log_success "LRC 转换完成"
        FINAL_SUB="$CONVERTED_SUB"
    else
        log_error "LRC 转换失败"
        exit 1
    fi
fi

# ==============================================
# 字幕同步处理 - 修正版
# ==============================================
case $SYNC_MODE in
    1)
        log_info "正在自动同步字幕（使用 FFsubsync）..."
        ffsubsync "$VIDEO_PATH" -i "$FINAL_SUB" -o "$SYNCED_SUB"
        if [ $? -eq 0 ]; then
            log_success "字幕自动同步完成"
            FINAL_SUB="$SYNCED_SUB"
        else
            log_error "自动同步失败，使用原字幕"
            exit 1
        fi
        ;;
    2)
        log_info "正在手动调整字幕偏移（${MANUAL_SHIFT}秒）..."
        python3 << EOF
import re

def parse_srt_time(t):
    h, m, s = t[:8].split(':')
    ms = int(t[9:12]) if ',' in t else 0
    return int(h)*3600000 + int(m)*60000 + int(s)*1000 + ms

def format_srt_time(ms):
    h = ms // 3600000
    ms %= 3600000
    m = ms // 60000
    ms %= 60000
    s = ms // 1000
    ms %= 1000
    return f"{h:02d}:{m:02d}:{s:02d},{ms:03d}"

shift_ms = int($MANUAL_SHIFT * 1000)

with open("$FINAL_SUB", "r", encoding="utf-8") as f:
    content = f.read()

pattern = r'(\d{2}:\d{2}:\d{2},\d{3}) --> (\d{2}:\d{2}:\d{2},\d{3})'

def shift_time(match):
    start, end = match.groups()
    new_start = parse_srt_time(start) + shift_ms
    new_end = parse_srt_time(end) + shift_ms
    return f"{format_srt_time(new_start)} --> {format_srt_time(new_end)}"

new_content = re.sub(pattern, shift_time, content)

with open("$SYNCED_SUB", "w", encoding="utf-8") as f:
    f.write(new_content)

print("偏移调整完成")
EOF
        if [ $? -eq 0 ]; then
            log_success "偏移调整完成"
            FINAL_SUB="$SYNCED_SUB"
        else
            log_error "偏移调整失败"
            exit 1
        fi
        ;;
    3)
        log_info "正在应用中文歌词压缩（比例: $CHINESE_SCALE）..."
        python3 << EOF
import re

def parse_srt_time(t):
    h, m, s = t[:8].split(':')
    ms = int(t[9:12])
    return int(h)*3600000 + int(m)*60000 + int(s)*1000 + ms

def format_srt_time(ms):
    h = ms // 3600000
    ms %= 3600000
    m = ms // 60000
    ms %= 60000
    s = ms // 1000
    ms %= 1000
    return f"{h:02d}:{m:02d}:{s:02d},{ms:03d}"

scale = $CHINESE_SCALE

with open("$FINAL_SUB", "r", encoding="utf-8") as f:
    content = f.read()

pattern = r'(\d{2}:\d{2}:\d{2},\d{3}) --> (\d{2}:\d{2}:\d{2},\d{3})'

def scale_time(match):
    start, end = match.groups()
    start_ms = parse_srt_time(start)
    end_ms = parse_srt_time(end)
    duration = end_ms - start_ms
    new_duration = int(duration * scale)
    new_end = start_ms + new_duration
    return f"{format_srt_time(start_ms)} --> {format_srt_time(new_end)}"

new_content = re.sub(pattern, scale_time, content)

with open("$SYNCED_SUB", "w", encoding="utf-8") as f:
    f.write(new_content)

print("中文歌词压缩完成")
EOF
        if [ $? -eq 0 ]; then
            log_success "中文歌词压缩完成"
            FINAL_SUB="$SYNCED_SUB"
        else
            log_error "中文歌词压缩失败"
            exit 1
        fi
        ;;
    4)
        log_info "使用原字幕直接合成"
        ;;
    *)
        log_error "无效的同步方式: $SYNC_MODE"
        exit 1
        ;;
esac

# ==============================================
# 执行 FFmpeg 合成
# ==============================================
OUTPUT_FILE="$OUTPUT_DIR/${OUTPUT_NAME}.mp4"
log_info "正在合成 MTV，这可能需要几分钟..."
log_info "输出文件: $OUTPUT_FILE"

ffmpeg -i "$VIDEO_PATH" -i "$AUDIO_PATH" \
       -vf "subtitles='$FINAL_SUB':force_style='FontName=$FONT_NAME,FontSize=24,PrimaryColour=&HFFFFFF,BorderStyle=1,Outline=1,Shadow=0,WrapStyle=1'" \
       -c:v libx264 -preset medium -crf 23 \
       -c:a aac -b:a 192k \
       -map 0:v:0 -map 1:a:0 -shortest \
       -y "$OUTPUT_FILE" 2>/dev/null

# ==============================================
# 检查结果
# ==============================================
if [ $? -eq 0 ]; then
    log_success "MTV 合成成功！"
    
    # 获取视频信息
    DURATION=$(ffprobe -v error -show_entries format=duration -of default=noprint_wrappers=1:nokey=1 "$OUTPUT_FILE" 2>/dev/null)
    SIZE=$(du -h "$OUTPUT_FILE" | cut -f1)
    
    log_info "视频信息: 时长 ${DURATION%.*}秒，大小 $SIZE"
    log_info "文件位置: $OUTPUT_FILE"
    
    # 删除临时文件
    if [ "$KEEP_TEMP" = false ]; then
        rm -f "$SYNCED_SUB" "$CONVERTED_SUB" 2>/dev/null
        log_info "临时文件已清理"
    fi
    
    # 在 WSL 中自动打开文件夹（可选）
    # if command -v explorer.exe &> /dev/null; then
    #     explorer.exe "$(wslpath -w "$OUTPUT_DIR")"
    # fi
else
    log_error "合成失败，请检查错误信息"
    exit 1
fi

log_success "处理完成！"
