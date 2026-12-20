#import <os/log.h>

#define YS_LOG_SUBSYSTEM "com.yyyywaiwai.yarimasunesugi"

static inline os_log_t YSLogGeneral(void) {
    static os_log_t log;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        log = os_log_create(YS_LOG_SUBSYSTEM, "YarimasuneSugi");
    });
    return log;
}

static inline os_log_t YSLogIconLibrary(void) {
    static os_log_t log;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        log = os_log_create(YS_LOG_SUBSYSTEM, "IconLibrary");
    });
    return log;
}
