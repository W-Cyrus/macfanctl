#include "smc.h"

#include <math.h>
#include <string.h>
#include <IOKit/IOKitLib.h>

#define SMC_KERNEL_INDEX  2
#define SMC_CMD_READ      5
#define SMC_CMD_WRITE     6
#define SMC_CMD_READ_IDX  8
#define SMC_CMD_KEYINFO   9

typedef struct { char major, minor, build, reserved[1]; uint16_t release; } smc_vers_t;
typedef struct { uint16_t version, length; uint32_t cpu, gpu, mem; } smc_plimit_t;
typedef struct { uint32_t dataSize, dataType; char attributes; } smc_keyinfo_t;
typedef char smc_bytes_t[32];

typedef struct {
    uint32_t key;
    smc_vers_t vers;
    smc_plimit_t plimit;
    smc_keyinfo_t keyInfo;
    char result;
    char status;
    char data8;
    uint32_t data32;
    smc_bytes_t bytes;
} smc_keydata_t;

static io_connect_t g_conn = 0;

static uint32_t key_to_u32(const char *s) {
    if (!s || strlen(s) != 4) return 0;
    return ((uint32_t)(uint8_t)s[0] << 24) | ((uint32_t)(uint8_t)s[1] << 16) |
           ((uint32_t)(uint8_t)s[2] << 8)  |  (uint32_t)(uint8_t)s[3];
}

int smc_open(void) {
    io_service_t service;
    if (g_conn) return 0;
    service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"));
    if (!service) return -1;
    if (IOServiceOpen(service, mach_task_self(), 0, &g_conn) != KERN_SUCCESS) {
        IOObjectRelease(service);
        g_conn = 0;
        return -2;
    }
    IOObjectRelease(service);
    return 0;
}

void smc_close(void) {
    if (g_conn) {
        IOServiceClose(g_conn);
        g_conn = 0;
    }
}

static int smc_call(smc_keydata_t *in, smc_keydata_t *out) {
    size_t outSize = sizeof(*out);
    kern_return_t kr;
    if (!g_conn) return -10;
    kr = IOConnectCallStructMethod(g_conn, SMC_KERNEL_INDEX, in, sizeof(*in), out, &outSize);
    if (kr != KERN_SUCCESS) return -(int)kr;
    return (int)out->result;
}

int smc_read_key(const char *key, uint32_t *type, uint32_t *size, uint8_t *bytes) {
    smc_keydata_t in, out;
    uint32_t k = key_to_u32(key);
    int rc;

    if (k == 0) return -19;

    memset(&in, 0, sizeof(in));
    memset(&out, 0, sizeof(out));
    in.key = k;
    in.data8 = SMC_CMD_KEYINFO;
    rc = smc_call(&in, &out);
    if (rc != 0) return rc;

    if (type) *type = out.keyInfo.dataType;
    if (size) *size = out.keyInfo.dataSize;
    if (bytes) {
        memset(&in, 0, sizeof(in));
        in.key = k;
        in.keyInfo = out.keyInfo;
        in.data8 = SMC_CMD_READ;
        rc = smc_call(&in, &out);
        if (rc != 0) return rc;
        memcpy(bytes, out.bytes, sizeof(out.bytes));
    }
    return 0;
}

int smc_write_key(const char *key, const uint8_t *bytes, uint32_t size) {
    smc_keydata_t in, out;
    uint32_t k = key_to_u32(key);
    uint32_t type = 0, keySize = 0;

    if (k == 0) return -19;
    if (!bytes && size > 0) return -19;
    if (smc_read_key(key, &type, &keySize, NULL) != 0) return -20;
    if (size > sizeof(in.bytes)) return -34;
    if (keySize != size) return -21;

    memset(&in, 0, sizeof(in));
    memset(&out, 0, sizeof(out));
    in.key = k;
    in.keyInfo.dataSize = keySize;
    in.keyInfo.dataType = type;
    in.data8 = SMC_CMD_WRITE;
    if (size > 0) memcpy(in.bytes, bytes, size);
    return smc_call(&in, &out);
}

double smc_decode_number(uint32_t type, const uint8_t *bytes, uint32_t size) {
    char t[5] = { (char)(type >> 24), (char)(type >> 16), (char)(type >> 8), (char)type, 0 };

    if (!bytes) return 0.0;
    if (!strcmp(t, "flt ")) {
        if (size < 4) return 0.0;
        /* Apple Silicon stores IEEE-754 floats little-endian in SMC. */
        uint8_t r[4] = { bytes[0], bytes[1], bytes[2], bytes[3] };
        float f;
        memcpy(&f, r, 4);
        return (double)f;
    }
    if (!strcmp(t, "fpe2")) {
        if (size < 2) return 0.0;
        return (double)((bytes[0] << 8) | bytes[1]) / 4.0;
    }
    if (!strcmp(t, "sp78")) {
        if (size < 2) return 0.0;
        return (double)(int16_t)((bytes[0] << 8) | bytes[1]) / 256.0;
    }
    if (!strcmp(t, "ui8 ")) {
        if (size < 1) return 0.0;
        return (double)bytes[0];
    }
    if (!strcmp(t, "ui16")) {
        if (size < 2) return 0.0;
        return (double)((bytes[0] << 8) | bytes[1]);
    }
    if (!strcmp(t, "ui32")) {
        if (size < 4) return 0.0;
        return (double)(((uint32_t)bytes[0] << 24) | ((uint32_t)bytes[1] << 16) |
                        ((uint32_t)bytes[2] << 8) | (uint32_t)bytes[3]);
    }
    if (!strcmp(t, "si8 ")) {
        if (size < 1) return 0.0;
        return (double)(int8_t)bytes[0];
    }
    if (!strcmp(t, "si16")) {
        if (size < 2) return 0.0;
        return (double)(int16_t)((bytes[0] << 8) | bytes[1]);
    }
    if (size == 1) return (double)bytes[0];
    if (size == 2) return (double)((bytes[0] << 8) | bytes[1]);
    return 0.0;
}

int smc_read_number(const char *key, double *out) {
    uint32_t type = 0, size = 0;
    uint8_t bytes[32];
    int rc;
    if (!out) return -19;
    rc = smc_read_key(key, &type, &size, bytes);
    if (rc != 0) return rc;
    if (size == 0 || size > 32) return -30;
    *out = smc_decode_number(type, bytes, size);
    return 0;
}

int smc_write_number(const char *key, double value) {
    uint32_t type = 0, size = 0;
    uint8_t bytes[32];
    char t[5];
    int rc;
    if (!isfinite(value)) return -35;
    rc = smc_read_key(key, &type, &size, NULL);
    if (rc != 0) return rc;
    t[0] = (char)(type >> 24); t[1] = (char)(type >> 16);
    t[2] = (char)(type >> 8);  t[3] = (char)type; t[4] = 0;
    memset(bytes, 0, sizeof(bytes));
    if (!strcmp(t, "flt ")) {
        float f;
        if (size != 4) return -31;
        if (value < 0.0 || value > 100000.0) return -35;
        f = (float)value;
        if (!isfinite(f)) return -35;
        memcpy(bytes, &f, 4);
    } else if (!strcmp(t, "fpe2")) {
        long long scaled;
        uint16_t v;
        if (size != 2) return -31;
        if (value < 0.0 || value > 16383.75) return -35;
        scaled = llround(value * 4.0);
        if (scaled < 0) scaled = 0;
        if (scaled > 65535) scaled = 65535;
        v = (uint16_t)scaled;
        bytes[0] = (uint8_t)(v >> 8); bytes[1] = (uint8_t)v;
    } else if (!strcmp(t, "ui8 ")) {
        long long rounded;
        if (size != 1) return -31;
        if (value < 0.0 || value > 255.0) return -35;
        rounded = llround(value);
        if (rounded < 0) rounded = 0;
        if (rounded > 255) rounded = 255;
        bytes[0] = (uint8_t)rounded;
    } else if (!strcmp(t, "ui16")) {
        long long rounded;
        uint16_t v;
        if (size != 2) return -31;
        if (value < 0.0 || value > 65535.0) return -35;
        rounded = llround(value);
        if (rounded < 0) rounded = 0;
        if (rounded > 65535) rounded = 65535;
        v = (uint16_t)rounded;
        bytes[0] = (uint8_t)(v >> 8); bytes[1] = (uint8_t)v;
    } else {
        return -32;
    }
    return smc_write_key(key, bytes, size);
}

int smc_read_u8(const char *key, uint8_t *out) {
    uint32_t type = 0, size = 0;
    uint8_t bytes[32];
    int rc;
    if (!out) return -19;
    rc = smc_read_key(key, &type, &size, bytes);
    if (rc != 0) return rc;
    if (size != 1) return -33;
    *out = bytes[0];
    return 0;
}

int smc_write_u8(const char *key, uint8_t value) {
    return smc_write_key(key, &value, 1);
}

uint32_t smc_key_count(void) {
    uint32_t type = 0, size = 0;
    uint8_t bytes[32];
    if (smc_read_key("#KEY", &type, &size, bytes) != 0) return 0;
    if (size == 4)
        return ((uint32_t)bytes[0] << 24) | ((uint32_t)bytes[1] << 16) |
               ((uint32_t)bytes[2] << 8) | (uint32_t)bytes[3];
    return 0;
}

int smc_key_at(uint32_t index, char out[5]) {
    smc_keydata_t in, outData;
    int rc;
    if (!out) return -19;
    memset(&in, 0, sizeof(in));
    memset(&outData, 0, sizeof(outData));
    in.data8 = SMC_CMD_READ_IDX;
    in.data32 = index;
    rc = smc_call(&in, &outData);
    if (rc != 0) return rc;
    out[0] = (char)(outData.key >> 24);
    out[1] = (char)(outData.key >> 16);
    out[2] = (char)(outData.key >> 8);
    out[3] = (char)outData.key;
    out[4] = 0;
    return 0;
}
