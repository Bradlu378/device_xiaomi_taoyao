/*
 * SPDX-FileCopyrightText: The LineageOS Project
 * SPDX-License-Identifier: Apache-2.0
 */

#define LOG_TAG "UdfpsHandler.taoyao"

#include <aidl/android/hardware/biometrics/fingerprint/BnFingerprint.h>
#include <android-base/logging.h>
#include <android-base/unique_fd.h>

#include <cerrno>
#include <chrono>
#include <fcntl.h>
#include <poll.h>
#include <sys/eventfd.h>
#include <unistd.h>
#include <mutex>
#include <thread>
#include <sys/ioctl.h>

#include <linux/xiaomi_touch.h>
#include <display/drm/mi_disp.h>

#include "UdfpsHandler.h"

#define COMMAND_NIT 10
#define PARAM_NIT_FOD 1
#define PARAM_NIT_NONE 0

#define COMMAND_FOD_PRESS_STATUS 1
#define PARAM_FOD_PRESSED 1
#define PARAM_FOD_RELEASED 0

#define FOD_STATUS_OFF 0
#define FOD_STATUS_ON 1

// Touchscreen and HBM
#define TOUCH_DEV_PATH "/dev/xiaomi-touch"
#define DISP_FEATURE_PATH "/dev/mi_display/disp_feature"
#define FOD_PRESS_STATUS_PATH "/sys/class/touch/touch_dev/fod_press_status"

#define TOUCH_MAGIC 'T'
#define TOUCH_IOC_GET_CUR_VALUE _IO(TOUCH_MAGIC, GET_CUR_VALUE)
#define TOUCH_IOC_SET_CUR_VALUE _IO(TOUCH_MAGIC, SET_CUR_VALUE)

using ::aidl::android::hardware::biometrics::fingerprint::AcquiredInfo;

// The display reports illumination and icon readiness as bits 0 and 1.
static constexpr uint32_t kFodReadyMask = 0x3;

struct disp_base displayBasePrimary = {
    .flag = 0,
    .disp_id = MI_DISP_PRIMARY,
};

class XiaomiUdfpsHandler : public UdfpsHandler {
  public:
    void init(fingerprint_device_t* device) {
        mDevice = device;
        touch_fd_ = android::base::unique_fd(open(TOUCH_DEV_PATH, O_RDWR));
        disp_fd_ = android::base::unique_fd(open(DISP_FEATURE_PATH, O_RDWR));

        int bufAod[MAX_BUF_SIZE] = {MI_DISP_PRIMARY, Touch_Aod_Enable, FOD_STATUS_ON};
        ioctl(touch_fd_.get(), TOUCH_IOC_SET_CUR_VALUE, &bufAod);

        press_fd_.reset(open(FOD_PRESS_STATUS_PATH, O_RDONLY | O_CLOEXEC));
        event_fd_.reset(open(DISP_FEATURE_PATH, O_RDONLY | O_NONBLOCK | O_CLOEXEC));
        stop_fd_.reset(eventfd(0, EFD_CLOEXEC));

        struct disp_event_req request = {.base = displayBasePrimary, .type = MI_DISP_EVENT_FOD};
        if (!event_fd_.ok() || ioctl(event_fd_.get(), MI_DISP_IOCTL_REGISTER_EVENT, &request) < 0) {
            PLOG(ERROR) << "Cannot subscribe to FOD display events";
            event_fd_.reset();
        }
        if (!press_fd_.ok() || !stop_fd_.ok()) {
            LOG(ERROR) << "Cannot monitor FOD press status";
            return;
        }

        // Reading once arms sysfs poll without reporting a synthetic edge.
        isTouchPressed();
        event_thread_ = std::thread([this]() { watchFodEvents(); });
    }

    ~XiaomiUdfpsHandler() {
        if (event_thread_.joinable()) {
            const uint64_t stop = 1;
            TEMP_FAILURE_RETRY(write(stop_fd_.get(), &stop, sizeof(stop)));
            event_thread_.join();
        }
    }

    void onFingerDown(uint32_t /*x*/, uint32_t /*y*/, float /*minor*/, float /*major*/) {
        LOG(INFO) << __func__;
        std::lock_guard lock(fod_mutex_);
        if (std::chrono::steady_clock::now() < ignore_down_until_) return;
        setFingerDown(true);
    }

    void onFingerUp() {
        LOG(INFO) << __func__;
        setFingerDown(false);
    }

    void onAcquired(int32_t result, int32_t vendorCode) {
        LOG(INFO) << __func__ << " result: " << result << " vendorCode: " << vendorCode;
        switch (static_cast<AcquiredInfo>(result)) {
            case AcquiredInfo::GOOD:
            case AcquiredInfo::PARTIAL:
            case AcquiredInfo::INSUFFICIENT:
            case AcquiredInfo::SENSOR_DIRTY:
            case AcquiredInfo::TOO_SLOW:
            case AcquiredInfo::TOO_FAST:
            case AcquiredInfo::TOO_DARK:
            case AcquiredInfo::TOO_BRIGHT:
            case AcquiredInfo::IMMOBILE:
            case AcquiredInfo::LIFT_TOO_SOON:
                setFingerDown(false);
                break;
            default:
                break;
        }

        /* vendorCode
         * 21: waiting for finger
         * 22: finger down
         * 23: finger up
         */
        if (vendorCode == 21) {
            setFodStatus(FOD_STATUS_ON);
        }
    }

    void onAuthenticationSucceeded() {
        std::lock_guard lock(fod_mutex_);
        ignore_down_until_ = std::chrono::steady_clock::now() + std::chrono::milliseconds(500);
        setFingerDown(false);
    }

    void onAuthenticationFailed() { setFingerDown(false); }

    void cancel() {
        LOG(INFO) << __func__;
        setFingerDown(false);
    }

  private:
    fingerprint_device_t* mDevice;
    std::recursive_mutex fod_mutex_;
    std::chrono::steady_clock::time_point ignore_down_until_{};
    bool finger_down_ = false;
    bool display_ready_ = false;
    bool scan_started_ = false;

    android::base::unique_fd touch_fd_;
    android::base::unique_fd disp_fd_;
    android::base::unique_fd press_fd_;
    android::base::unique_fd event_fd_;
    android::base::unique_fd stop_fd_;
    std::thread event_thread_;

    bool isTouchPressed() const {
        char value;
        return TEMP_FAILURE_RETRY(pread(press_fd_.get(), &value, sizeof(value), 0)) == 1 &&
               value == '1';
    }

    void maybeStartScan() {
        if (!finger_down_ || !display_ready_ || scan_started_ || !isTouchPressed()) return;

        scan_started_ = true;
        LOG(INFO) << "FOD display ready, starting scan";
        mDevice->extCmd(mDevice, COMMAND_NIT, PARAM_NIT_FOD);
    }

    void readDisplayEvents() {
        // Only MI_DISP_EVENT_FOD is registered. Each event carries one u32.
        struct {
            struct disp_event header;
            uint32_t value;
        } event;
        while (true) {
            const ssize_t size = TEMP_FAILURE_RETRY(read(event_fd_.get(), &event, sizeof(event)));
            if (size < 0 && errno == EAGAIN) return;
            if (size != static_cast<ssize_t>(sizeof(event)) || event.header.length != sizeof(event)) {
                if (size < 0) PLOG(ERROR) << "Cannot read FOD display event";
                else if (size != 0) LOG(ERROR) << "Invalid FOD display event size " << size;
                return;
            }
            if (event.header.disp_id != MI_DISP_PRIMARY ||
                event.header.type != MI_DISP_EVENT_FOD) continue;

            display_ready_ = (event.value & kFodReadyMask) == kFodReadyMask && isTouchPressed();
        }
    }

    void watchFodEvents() {
        struct pollfd fds[] = {
            {.fd = stop_fd_.get(), .events = POLLIN, .revents = 0},
            {.fd = press_fd_.get(), .events = POLLPRI | POLLERR, .revents = 0},
            {.fd = event_fd_.get(), .events = POLLIN, .revents = 0},
        };
        while (true) {
            if (TEMP_FAILURE_RETRY(poll(fds, 3, -1)) < 0) {
                PLOG(ERROR) << "Cannot poll FOD events";
                return;
            }
            if (fds[0].revents) return;

            std::lock_guard lock(fod_mutex_);
            if (fds[1].revents & (POLLPRI | POLLERR)) {
                const bool pressed = isTouchPressed();
                if (!pressed) setFingerDown(false);
                mDevice->extCmd(mDevice, COMMAND_FOD_PRESS_STATUS,
                                pressed ? PARAM_FOD_PRESSED : PARAM_FOD_RELEASED);
            }
            if (fds[2].revents & POLLIN) readDisplayEvents();
            if (fds[2].revents & (POLLERR | POLLHUP | POLLNVAL)) {
                LOG(ERROR) << "FOD display event stream closed";
                fds[2].fd = -1;
                display_ready_ = false;
            }
            maybeStartScan();
        }
    }

    void setFodStatus(int value) {
        int buf[MAX_BUF_SIZE] = {MI_DISP_PRIMARY, Touch_Fod_Enable, value};
        ioctl(touch_fd_.get(), TOUCH_IOC_SET_CUR_VALUE, &buf);
    }

    void setFingerDown(bool pressed) {
        std::lock_guard lock(fod_mutex_);
        if (!pressed) {
            finger_down_ = false;
            display_ready_ = false;
            const bool was_scanning = scan_started_;
            scan_started_ = false;
            if (was_scanning) mDevice->extCmd(mDevice, COMMAND_NIT, PARAM_NIT_NONE);
        } else {
            if (finger_down_) return;
            finger_down_ = true;
        }
        setFodStatus(pressed ? FOD_STATUS_ON : FOD_STATUS_OFF);

        struct disp_feature_req req = {
            .base = displayBasePrimary,
            .feature_id = DISP_FEATURE_LOCAL_HBM,
            .feature_val = pressed ? LOCAL_HBM_NORMAL_WHITE_1000NIT : LOCAL_HBM_OFF_TO_NORMAL,
        };
        if (ioctl(disp_fd_.get(), MI_DISP_IOCTL_SET_FEATURE, &req) < 0) {
            PLOG(WARNING) << "Cannot set FOD illumination: " << pressed;
        }
        if (pressed) maybeStartScan();
    }
};

static UdfpsHandler* create() {
    return new XiaomiUdfpsHandler();
}

static void destroy(UdfpsHandler* handler) {
    delete handler;
}

extern "C" UdfpsHandlerFactory UDFPS_HANDLER_FACTORY = {
        .create = create,
        .destroy = destroy,
};
