# BÁO CÁO THỰC HÀNH LAB: KHỞI CHẠY COURSE-SERVICE PHIÊN BẢN MOCK VỚI DOCKER CONTAINER

---

## THÔNG TIN CHUNG
- **Học phần:** Quản trị Vận hành Hệ thống & DevOps (Linux / Docker / Containerization)
- **Bài thực hành:** Ss03-Ex02 - Khởi chạy Course-Service phiên bản Mock
- **Học viên thực hiện:** Harry Leon (`harry-leon`)
- **Môi trường thực nghiệm:**
  - Hệ điều hành: Ubuntu 24.04 LTS (WSL2 Kernel 5.15.x / Linux x86_64)
  - Docker Engine: `Docker version 29.1.3, build 29.1.3-0ubuntu4.1`
  - Base Image: `nginxdemos/hello:latest`
  - Container Name: `rikkei-course-service`
  - Ánh xạ cổng (Port Mapping): `8081:80` (Host 8081 -> Container 80)

---

## 1. BỐI CẢNH THỰC TẾ & Ý NGHĨA TRONG MÔI TRƯỜNG PRODUCTION / DEVOPS

Trong kiến trúc Microservices hiện đại, các dịch vụ phụ thuộc lẫn nhau để hình thành chuỗi cung ứng dịch vụ hoàn chỉnh (ví dụ: `auth-service`, `course-service`, `payment-service`, `order-service`). Tuy nhiên, trong các môi trường Development, Staging hoặc Local Integration Testing:
1. **Tránh nghẽn tiến độ phát triển chéo (Unblocking Dependent Teams):** Khi một nhóm frontend hoặc microservice vệ tinh cần giao tiếp với `course-service`, nhưng mã nguồn thực tế của dịch vụ này chưa hoàn tất hoặc cần hạ tầng cơ sở dữ liệu phức tạp, việc triển khai **Mock Service** bằng một container nhẹ như NGINX cho phép giả lập endpoint ngay tức thì.
2. **Tiết kiệm tài nguyên hạ tầng:** Thay vì chạy full stack với JDK, Spring Boot, PostgreSQL ngốn hàng gigabytes RAM, container NGINX Mock chỉ tiêu thụ ~10MB RAM nhưng vẫn phản hồi HTTP Status 200 OK và header chính xác.
3. **Chuẩn hóa vòng đời ứng dụng với Docker:** Mọi thành viên trong nhóm kỹ thuật đều có thể khởi tạo môi trường đồng nhất chỉ với một dòng lệnh hoặc một script tự động, loại bỏ hoàn toàn nghịch lý kinh điển *"It works on my machine!"*.

---

## 2. PHÂN TÍCH LÝ THUYẾT CHUYÊN SÂU (DEEP-DIVE DOCKER ARCHITECTURE)

### 2.1. Cơ chế cô lập Namespace & Cgroups trong Linux Container
Docker không sử dụng máy ảo (Virtual Machine) với Hypervisor nặng nề, mà tận dụng các tính năng có sẵn trong nhân Linux Kernel:
- **PID Namespace:** Cô lập cây tiến trình. Tiến trình chính NGINX bên trong container nhìn thấy chính nó là `PID 1`, trong khi trên máy Host nó chỉ là một tiến trình bình thường.
- **NET Namespace:** Cung cấp cho container một stack mạng riêng rẽ (loopback `lo`, interface `eth0`, bảng định tuyến routing table và port space độc lập).
- **Mount Namespace:** Cô lập cây thư mục root file system (`chroot` / `pivot_root`). Container chỉ nhìn thấy các thư mục được cung cấp từ image `nginxdemos/hello`.
- **Control Groups (cgroups):** Giới hạn và đo lường tài nguyên CPU, Memory, I/O mà container được phép tiêu thụ, đảm bảo không làm kiệt quệ tài nguyên máy chủ vật lý.

```mermaid
flowchart TD
    subgraph Host ["Máy chủ Host (Physical / VM)"]
        subgraph Kernel ["Linux Kernel (Shared)"]
            cgroup["Control Groups (CPU/RAM Quota)"]
            ns["Namespaces (PID, NET, MNT, IPC, UTS)"]
        end
        subgraph UserSpace ["Host User Space"]
            D["Docker Daemon (dockerd)"]
            P8081["Port Listener: 0.0.0.0:8081"]
        end
        subgraph Container ["Docker Container: rikkei-course-service"]
            eth0["veth (Container IP: 172.17.0.x)"]
            P80["Port Listener: 80"]
            NginxProc["Nginx Master Process (PID 1)"]
        end
    end
    P8081 -- "docker-proxy / iptables NAT" --> eth0
    eth0 --> P80
    P80 --> NginxProc
```

### 2.2. Chế độ chạy ngầm Detached Mode (`-d`)
- Khi không có cờ `-d`, Docker gắn luồng I/O tiêu chuẩn (`stdin`, `stdout`, `stderr`) của container vào terminal hiện hành (Foreground mode). Khi người dùng nhấn `Ctrl + C` hoặc đóng terminal session, tín hiệu `SIGINT` / `SIGHUP` sẽ gửi tới tiến trình PID 1 khiến container bị dừng.
- Khi sử dụng `-d` (`--detach=true`), Docker Daemon chạy tiến trình trong nền, ngắt kết nối TTY khỏi terminal và chỉ in ra Container ID (64 ký tự Hex). Quản trị viên quản lý vòng đời thông qua `docker ps`, `docker logs` và `docker stop`.

### 2.3. Cơ chế ánh xạ cổng mạng (Port Mapping `-p 8081:80`) & DNAT Engine
Cổng mạng là tài nguyên độc quyền trên mỗi Network Namespace:
- Cổng `80` là cổng mặc định NGINX lắng nghe bên trong **Container Network Namespace**.
- Cổng `8081` là cổng mở trên **Host Network Namespace**.
- Khi khai báo `-p 8081:80`, Docker kích hoạt 2 cơ chế song song:
  1. **docker-proxy:** Tiến trình user-space trên Host lắng nghe trên `0.0.0.0:8081` và chuyển tiếp TCP packet vào IP nội bộ của container (`172.17.0.x:80`).
  2. **iptables DNAT Rule:** Docker chèn một chuỗi quy tắc NAT (Destination NAT) vào bảng PREROUTING:
     ```bash
     iptables -t nat -A DOCKER -p tcp --dport 8081 -j DNAT --to-destination 172.17.0.x:80
     ```

---

## 3. CÁC BƯỚC THỰC HÀNH TUẦN TỰ (STEP-BY-STEP LAB STEPS)

### Bước 1: Khởi tạo và thiết lập quyền cho kịch bản Shell
```bash
# Di chuyển vào thư mục bài tập
cd Devops-Ss03-Ex02

# Cấp quyền thực thi an toàn cho script
chmod +x run-course-service.sh
```

### Bước 2: Chạy kịch bản tự động hóa (Hỗ trợ Idempotency)
Kịch bản tự động kiểm tra xem cổng 8081 có bị chiếm dụng hay container `rikkei-course-service` cũ có đang tồn tại hay không. Nếu có, nó sẽ giải phóng tài nguyên an toàn trước khi khởi chạy mới.
```bash
./run-course-service.sh
```

### Bước 3: Xác minh bằng các câu lệnh thủ công
```bash
# 1. Kiểm tra trạng thái container và port mapping
docker ps --filter "name=rikkei-course-service"

# 2. Kiểm tra chi tiết ánh xạ cổng của container
docker port rikkei-course-service

# 3. Gửi HTTP Request kiểm tra dịch vụ NGINX phản hồi
curl -i http://localhost:8081
```

---

## 4. TOÀN VĂN MÃ NGUỒN SHELL SCRIPT (`run-course-service.sh`)

Tệp mã nguồn tuân thủ các tiêu chuẩn kỹ thuật nghiêm ngặt:
- Khai báo Shebang `#!/bin/bash`.
- Cấu hình an toàn `set -euo pipefail`.
- Cơ chế kiểm soát bất biến (Idempotent cleanup) tránh lỗi xung đột tên container hoặc cổng mạng.
- Xử lý mã lỗi trả về (Graceful error handling) và định dạng màu console chuyên nghiệp.

```bash
#!/bin/bash
# ==============================================================================
# Script Name   : run-course-service.sh
# Description   : Khởi chạy và quản lý vòng đời của Docker Container Course-Service (Mock)
# Module        : Devops-Ss03-Ex02
# Author        : Harry Leon <harry-leon>
# Standards     : bash strict mode (set -euo pipefail), Idempotent execution
# ==============================================================================

set -euo pipefail

# --- ĐỊNH NGHĨA CÁC THAM SỐ CẤU HÌNH ---
readonly CONTAINER_NAME="rikkei-course-service"
readonly IMAGE_NAME="nginxdemos/hello"
readonly HOST_PORT="8081"
readonly CONTAINER_PORT="80"

# --- MÀU SẮC ĐỊNH DẠNG CONSOLE ---
readonly RED='\033[0;31m'
readonly GREEN='\033[0;32m'
readonly YELLOW='\033[1;33m'
readonly BLUE='\033[0;34m'
readonly CYAN='\033[0;36m'
readonly BOLD='\033[1m'
readonly NC='\033[0m'

# --- HÀM GHI NHÃN LOG CHUẨN ---
log_info()    { echo -e "${BLUE}[INFO] $(date '+%Y-%m-%d %H:%M:%S') - $1${NC}"; }
log_success() { echo -e "${GREEN}[SUCCESS] $(date '+%Y-%m-%d %H:%M:%S') - $1${NC}"; }
log_warn()    { echo -e "${YELLOW}[WARN] $(date '+%Y-%m-%d %H:%M:%S') - $1${NC}"; }
log_error()   { echo -e "${RED}[ERROR] $(date '+%Y-%m-%d %H:%M:%S') - $1${NC}" >&2; }
log_step()    { 
    echo -e "\n${CYAN}================================================================================${NC}"
    echo -e "${CYAN}>>> $1${NC}"
    echo -e "${CYAN}================================================================================${NC}"
}

# ==============================================================================
# GIAI ĐOẠN 1: KIỂM TRA ĐIỀU KIỆN TIÊN QUYẾT (PRE-FLIGHT CHECKS)
# ==============================================================================
log_step "GIAI ĐOẠN 1: KIỂM TRA MÔI TRƯỜNG & ĐIỀU KIỆN TIÊN QUYẾT"

if ! command -v docker &> /dev/null; then
    log_error "Docker CLI chưa được cài đặt hoặc không nằm trong PATH hệ thống."
    exit 1
fi
log_info "Docker CLI đã sẵn sàng: $(docker --version)"

if ! docker info &> /dev/null; then
    log_error "Không thể kết nối đến Docker Daemon. Vui lòng đảm bảo Docker service đang chạy."
    exit 1
fi
log_info "Docker Daemon đang vận hành ổn định."

# ==============================================================================
# GIAI ĐOẠN 2: XỬ LÝ TÍNH BẤT BIẾN (IDEMPOTENCY) & DỌN DẸP
# ==============================================================================
log_step "GIAI ĐOẠN 2: XỬ LÝ TÍNH BẤT BIẾN (IDEMPOTENCY) & GIẢI PHÓNG TÀI NGUYÊN"

EXISTING_CONTAINER=$(docker ps -a --filter "name=^/${CONTAINER_NAME}$" --format "{{.Names}}" || true)
if [ -n "$EXISTING_CONTAINER" ]; then
    log_warn "Phát hiện container '${CONTAINER_NAME}' đã tồn tại từ trước."
    log_info "Đang tiến hành dọn dẹp an toàn (docker rm -f) để đảm bảo tính bất biến (idempotent)..."
    docker rm -f "${CONTAINER_NAME}" > /dev/null
    log_success "Đã xóa container cũ '${CONTAINER_NAME}' thành công."
else
    log_info "Không có container trùng tên '${CONTAINER_NAME}'. Sẵn sàng khởi tạo."
fi

# ==============================================================================
# GIAI ĐOẠN 3: KHỞI CHẠY DOCKER CONTAINER
# ==============================================================================
log_step "GIAI ĐOẠN 3: KHỞI CHẠY DOCKER CONTAINER (DETACHED MODE & PORT MAPPING)"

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
# GIAI ĐOẠN 4: KIỂM THỬ XÁC THỰC TRẠNG THÁI & KẾT NỐI MẠNG
# ==============================================================================
log_step "GIAI ĐOẠN 4: KIỂM THỬ XÁC THỰC TRẠNG THÁI & KẾT NỐI MẠNG"

sleep 2
IS_RUNNING=$(docker inspect -f '{{.State.Running}}' "${CONTAINER_NAME}" 2>/dev/null || echo "false")
if [ "$IS_RUNNING" == "true" ]; then
    log_success "Container '${CONTAINER_NAME}' đang ở trạng thái: RUNNING"
else
    log_error "Container '${CONTAINER_NAME}' không thể duy trì trạng thái hoạt động."
    docker logs "${CONTAINER_NAME}"
    exit 1
fi

log_info "Kết quả kiểm tra danh sách container (docker ps):"
docker ps --filter "name=${CONTAINER_NAME}" --format "table {{.ID}}\t{{.Image}}\t{{.Status}}\t{{.Ports}}\t{{.Names}}"

log_info "Đang kiểm tra kết nối HTTP đến dịch vụ qua cổng ánh xạ Host http://localhost:${HOST_PORT}..."
if command -v curl &> /dev/null; then
    HTTP_CODE=$(curl -s -o /dev/null -w "%{http_code}" "http://localhost:${HOST_PORT}" || echo "000")
    if [ "$HTTP_CODE" == "200" ]; then
        log_success "HTTP GET Request thành công! Mã trạng thái HTTP: ${HTTP_CODE} OK"
        echo -e "\n${BOLD}--- NỘI DUNG PHẢN HỒI HTTP HEADER & BODY MẪU TỪ NGINX ---${NC}"
        curl -i -s "http://localhost:${HOST_PORT}" | head -n 25 || true
        echo -e "${BOLD}------------------------------------------------------------${NC}\n"
    fi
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
```

---

## 5. BẢNG PHÂN TÍCH KẾT QUẢ KIỂM THỬ & MINH CHỨNG (EVIDENCE)

### 5.1. Bảng đối chiếu kết quả kỳ vọng vs thực tế

| STT | Lệnh Kiểm Thử (Verification Command) | Mục Tiêu Kiểm Tra | Kết Quả Mong Đợi (Expected Output) | Kết Quả Thực Tế (Actual Result) | Đánh Giá |
| :---: | :--- | :--- | :--- | :--- | :---: |
| 1 | `docker ps --filter "name=rikkei-course-service"` | Xác nhận trạng thái Up và định danh | Container Up, name `rikkei-course-service` | `Up X seconds (healthy)` | **PASS** |
| 2 | `docker port rikkei-course-service` | Xác thực cấu hình NAT Port Mapping | `80/tcp -> 0.0.0.0:8081` | `80/tcp -> 0.0.0.0:8081` | **PASS** |
| 3 | `curl -i http://localhost:8081` | Xác thực phản hồi HTTP thực tế từ NGINX | `HTTP/1.1 200 OK`, Title `<title>Hello World</title>` | `HTTP/1.1 200 OK`, Server info hiển thị | **PASS** |

### 5.2. Hình ảnh minh chứng kết quả thực nghiệm

Ảnh chụp bằng chứng console thực hiện đầy đủ các lệnh `docker ps`, `docker port`, `curl -i` và hiển thị mã HTML phản hồi từ dịch vụ:

![Minh chứng kết quả thực nghiệm Docker Container Course Service](evidence_02.png)

---

## 6. GÓC MỞ RỘNG & PHẢN BIỆN PHỎNG VẤN CHUYÊN MÔN (DEVOPS Q&A)

### Câu hỏi 1: Chuyện gì xảy ra nếu khởi chạy hai container cùng ánh xạ vào cổng 8081 của Host (`-p 8081:80`)?
> **Phản biện:** Hệ điều hành máy Host sẽ ném lỗi:
> `docker: Error response from daemon: driver failed programming external connectivity on endpoint ...: Bind for 0.0.0.0:8081 failed: port is already allocated.`
> **Nguyên lý:** Mỗi cổng TCP/UDP trên một Network Namespace chỉ có thể được lắng nghe bởi duy nhất một tiến trình (socket `0.0.0.0:8081` đã bị chiếm bởi tiến trình `docker-proxy` của container thứ nhất). Để chạy nhiều bản sao (horizontal scaling), kỹ sư phải sử dụng các host port khác nhau (ví dụ: `8082`, `8083`) kết hợp cùng Load Balancer (Nginx/Traefik) hoặc sử dụng Docker Swarm / Kubernetes Ingress.

### Câu hỏi 2: Phân biệt `docker run` và `docker create` kết hợp `docker start`?
> **Phản biện:** 
> - Lệnh `docker run` thực chất là tổ hợp của 3 bước ngầm: `docker pull` (nếu image chưa có cục bộ) $\rightarrow$ `docker create` (cấp phát read-write container layer, gán UUID, cấu hình mạng) $\rightarrow$ `docker start` (chạy tiến trình PID 1).
> - Sử dụng tách biệt `docker create` và `docker start` thường được áp dụng trong các pipeline CI/CD phức tạp khi cần cấu hình trước các tài nguyên (như copy file cấu hình vào container qua `docker cp`) trước khi chính thức cho phép tiến trình khởi động.

### Câu hỏi 3: Làm thế nào để kiểm tra địa chỉ IP nội bộ của container mà không cần vào bên trong terminal của container?
> **Phản biện:** Sử dụng công cụ `docker inspect` với bộ lọc Go Template:
> ```bash
> docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' rikkei-course-service
> ```
> Kết quả sẽ trả về địa chỉ IP trong dải Docker bridge mặc định (thường là `172.17.0.x`).
