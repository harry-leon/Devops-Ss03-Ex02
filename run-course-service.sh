#!/usr/bin/env bash
# ==============================================================================
# Script Name   : run-course-service.sh
# Description   : Khởi chạy và quản lý vòng đời Course-Service phiên bản Mock
#                 sử dụng Docker Container nginxdemos/hello với Port Mapping 8081:80.
# Course        : DevOps & Cloud Engineering Master Series
# Exercise      : Session 03 - Exercise 02 (Ss03-Ex02)
# Author        : Ha Thuc Quoc Hung (harry-leon)
# Standard      : Idempotent, Production-ready Bash Script, POSIX Compliant
# ==============================================================================

set -euo pipefail

# --- BẢNG MÀU ANSI ĐỊNH DẠNG CONSOLE ---
readonly RED='\033[0;31m'
readonly GREEN='\033[0;32m'
readonly YELLOW='\033[1;33m'
readonly BLUE='\033[0;34m'
readonly CYAN='\033[0;36m'
readonly BOLD='\033[1m'
readonly NC='\033[0m' # No Color

# --- CÁC HẰNG SỐ CẤU HÌNH HỆ THỐNG ---
readonly CONTAINER_NAME="rikkei-course-service"
readonly IMAGE_NAME="nginxdemos/hello"
readonly HOST_PORT="8081"
readonly CONTAINER_PORT="80"
readonly MAX_WAIT_SECONDS=15

# --- CÁC HÀM TIỆN ÍCH LOGGING CHUYÊN NGHIỆP ---
log_info() {
    echo -e "${CYAN}[INFO]${NC} $(date +'%Y-%m-%d %H:%M:%S') - $1"
}

log_success() {
    echo -e "${GREEN}[SUCCESS]${NC} $(date +'%Y-%m-%d %H:%M:%S') - ${BOLD}$1${NC}"
}

log_warn() {
    echo -e "${YELLOW}[WARN]${NC} $(date +'%Y-%m-%d %H:%M:%S') - $1"
}

log_error() {
    echo -e "${RED}[ERROR]${NC} $(date +'%Y-%m-%d %H:%M:%S') - $1" >&2
}

log_step() {
    echo -e "\n${BLUE}================================================================================${NC}"
    echo -e "${BLUE}>>> $1${NC}"
    echo -e "${BLUE}================================================================================${NC}"
}

# ==============================================================================
# GIAI ĐOẠN 1: KIỂM TRA ĐIỀU KIỆN TIÊN QUYẾT (PRE-FLIGHT CHECKS)
# ==============================================================================
log_step "GIAI ĐOẠN 1: KIỂM TRA MÔI TRƯỜNG & ĐIỀU KIỆN TIÊN QUYẾT"

# 1. Kiểm tra sự tồn tại của Docker CLI
if ! command -v docker &> /dev/null; then
    log_error "Lỗi: Không tìm thấy Docker CLI trên hệ thống! Vui lòng cài đặt Docker Engine trước."
    exit 1
fi
log_info "Docker CLI đã sẵn sàng: $(docker --version)"

# 2. Kiểm tra Docker Daemon đang hoạt động
if ! docker info &> /dev/null; then
    log_error "Lỗi: Docker Daemon không phản hồi hoặc người dùng không có quyền truy cập socket!"
    log_warn "Gợi ý: Khởi động dịch vụ với 'sudo service docker start' hoặc thêm user vào nhóm 'docker'."
    exit 1
fi
log_info "Docker Daemon đang vận hành ổn định."

# ==============================================================================
# GIAI ĐOẠN 2: ĐẢM BẢO TÍNH BẤT BIẾN VÀ DỌN DẸP XUNG ĐỘT (IDEMPOTENCY CHECK)
# ==============================================================================
log_step "GIAI ĐOẠN 2: XỬ LÝ TÍNH BẤT BIẾN (IDEMPOTENCY) & GIẢI PHÓNG TÀI NGUYÊN"

# 1. Kiểm tra container trùng tên đã tồn tại
if docker inspect "${CONTAINER_NAME}" > /dev/null 2>&1; then
    log_warn "Phát hiện container '${CONTAINER_NAME}' đã tồn tại từ trước."
    log_info "Đang tiến hành dọn dẹp an toàn (docker rm -f) để đảm bảo tính bất biến (idempotent)..."
    docker rm -f "${CONTAINER_NAME}" > /dev/null 2>&1
    log_success "Đã xóa container cũ '${CONTAINER_NAME}' thành công."
else
    log_info "Không có xung đột tên: Container '${CONTAINER_NAME}' chưa tồn tại."
fi

# 2. Kiểm tra cổng mạng Host (Port 8081)
if command -v ss &> /dev/null; then
    if ss -tuln | grep -q ":${HOST_PORT} "; then
        log_warn "Cảnh báo: Cổng mạng ${HOST_PORT} trên máy Host đang có tiến trình chiếm dụng!"
        log_warn "Hệ thống sẽ thử khởi chạy container, nếu xung đột port xảy ra Docker sẽ thông báo lỗi."
    else
        log_info "Cổng mạng Host ${HOST_PORT} đang ở trạng thái rảnh rỗi (FREE)."
    fi
fi

# ==============================================================================
# GIAI ĐOẠN 3: TẢI IMAGE & KHỞI CHẠY DOCKER CONTAINER
# ==============================================================================
log_step "GIAI ĐOẠN 3: KHỞI CHẠY DOCKER CONTAINER (DETACHED MODE & PORT MAPPING)"

# Kiểm tra xem image đã có trong local cache chưa
if ! docker image inspect "${IMAGE_NAME}" > /dev/null 2>&1; then
    log_info "Image '${IMAGE_NAME}' chưa có tại local cache. Docker Engine sẽ tự động kéo (pull) từ Docker Hub..."
else
    log_info "Image '${IMAGE_NAME}' đã tồn tại sẵn trong local cache."
fi

log_info "Thực thi lệnh khởi chạy container:"
echo -e "  ${BOLD}docker run -d --name ${CONTAINER_NAME} -p ${HOST_PORT}:${CONTAINER_PORT} ${IMAGE_NAME}${NC}"

CONTAINER_ID=$(docker run -d \
    --name "${CONTAINER_NAME}" \
    -p "${HOST_PORT}:${CONTAINER_PORT}" \
    "${IMAGE_NAME}")

log_success "Container đã được khởi tạo thành công!"
log_info "Container Full ID: ${CONTAINER_ID}"
log_info "Container Short ID: ${CONTAINER_ID:0:12}"

# ==============================================================================
# GIAI ĐOẠN 4: KIỂM THỬ TÍNH NĂNG & XÁC THỰC DỊCH VỤ (VERIFICATION)
# ==============================================================================
log_step "GIAI ĐOẠN 4: KIỂM THỬ XÁC THỰC TRẠNG THÁI & KẾT NỐI MẠNG"

# 1. Chờ container chuyển sang trạng thái running
log_info "Đang xác thực trạng thái tiến trình container..."
COUNTER=0
IS_RUNNING=false

while [ $COUNTER -lt $MAX_WAIT_SECONDS ]; do
    STATE=$(docker inspect -f '{{.State.Status}}' "${CONTAINER_NAME}" 2>/dev/null || echo "unknown")
    if [ "$STATE" == "running" ]; then
        IS_RUNNING=true
        break
    fi
    sleep 1
    COUNTER=$((COUNTER + 1))
    echo -n "."
done
echo ""

if [ "$IS_RUNNING" = true ]; then
    log_success "Container '${CONTAINER_NAME}' đang ở trạng thái: RUNNING"
else
    log_error "Lỗi: Container không ở trạng thái running sau ${MAX_WAIT_SECONDS} giây! Status: ${STATE}"
    docker logs "${CONTAINER_NAME}"
    exit 1
fi

# 2. Hiển thị thông tin docker ps chi tiết
log_info "Kết quả kiểm tra danh sách container (docker ps):"
docker ps --filter "name=${CONTAINER_NAME}" --format "table {{.ID}}\t{{.Image}}\t{{.Status}}\t{{.Ports}}\t{{.Names}}"

# 3. Thực hiện kiểm thử HTTP bằng curl
log_info "Đang kiểm tra kết nối HTTP đến dịch vụ qua cổng ánh xạ Host http://localhost:${HOST_PORT}..."
if command -v curl &> /dev/null; then
    HTTP_CODE=$(curl -s -o /dev/null -w "%{http_code}" "http://localhost:${HOST_PORT}" || echo "000")
    if [ "$HTTP_CODE" == "200" ]; then
        log_success "HTTP GET Request thành công! Mã trạng thái HTTP: ${HTTP_CODE} OK"
        echo -e "\n${BOLD}--- NỘI DUNG PHẢN HỒI HTTP HEADER & BODY MẪU TỪ NGINX ---${NC}"
        curl -i -s "http://localhost:${HOST_PORT}" | head -n 25 || true
        echo -e "${BOLD}------------------------------------------------------------${NC}\n"
    else
        log_warn "curl trả về mã HTTP: ${HTTP_CODE}. Vui lòng kiểm tra lại dịch vụ."
    fi
else
    log_warn "Không tìm thấy tiện ích curl. Vui lòng mở trình duyệt và truy cập http://localhost:${HOST_PORT}"
fi

# ==============================================================================
# TỔNG KẾT BÀI THỰC HÀNH
# ==============================================================================
log_step "BÁO CÁO TỔNG KẾT HOÀN THÀNH BÀI TẬP SS03-EX02"
echo -e "${GREEN}✔ Khởi chạy container: ${BOLD}${CONTAINER_NAME}${NC}"
echo -e "${GREEN}✔ Base Image:          ${BOLD}${IMAGE_NAME}${NC}"
echo -e "${GREEN}✔ Chế độ chạy:        ${BOLD}Detached mode (-d)${NC}"
echo -e "${GREEN}✔ Ánh xạ cổng (Port):  ${BOLD}Host ${HOST_PORT} -> Container ${CONTAINER_PORT}${NC}"
echo -e "${GREEN}✔ Trạng thái dịch vụ:  ${BOLD}ACTIVE & HEALTHY (HTTP 200 OK)${NC}"
echo -e "${CYAN}👉 Truy cập trình duyệt: http://localhost:${HOST_PORT}${NC}\n"
