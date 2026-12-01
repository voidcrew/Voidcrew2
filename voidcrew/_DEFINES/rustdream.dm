#define RD_LIB "rustdream"
#define RD_CALL(name) call_ext(RD_LIB, "byond:" + name)

#define RD_JOB_QUEUED 0
#define RD_JOB_RUNNING 1
#define RD_JOB_DONE 2
#define RD_JOB_FAILED 3
#define RD_JOB_CANCELLED 4
