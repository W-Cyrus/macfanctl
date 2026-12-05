#include <stdio.h>
#include <stdint.h>
#include <string.h>
#include <stdlib.h>
#include <IOKit/IOKitLib.h>

#define KERNEL_INDEX_SMC 2
#define SMC_CMD_READ_BYTES 5
#define SMC_CMD_READ_INDEX 8
#define SMC_CMD_READ_KEYINFO 9

typedef struct { char major; char minor; char build; char reserved[1]; uint16_t release; } SMCKeyData_vers_t;
typedef struct { uint16_t version; uint16_t length; uint32_t cpuPLimit; uint32_t gpuPLimit; uint32_t memPLimit; } SMCKeyData_pLimitData_t;
typedef struct { uint32_t dataSize; uint32_t dataType; char dataAttributes; } SMCKeyData_keyInfo_t;
typedef char SMCBytes_t[32];

typedef struct {
    uint32_t key;
    SMCKeyData_vers_t vers;
    SMCKeyData_pLimitData_t pLimitData;
    SMCKeyData_keyInfo_t keyInfo;
    char result;
    char status;
    char data8;
    uint32_t data32;
    SMCBytes_t bytes;
} SMCKeyData_t;

static uint32_t str2key(const char *s) {
    return ((uint32_t)(unsigned char)s[0] << 24) | ((uint32_t)(unsigned char)s[1] << 16) |
           ((uint32_t)(unsigned char)s[2] << 8) | (uint32_t)(unsigned char)s[3];
}
static void key2str(uint32_t k, char *out) {
    out[0] = (k >> 24) & 0xff; out[1] = (k >> 16) & 0xff;
    out[2] = (k >> 8) & 0xff;  out[3] = k & 0xff; out[4] = 0;
}
static io_connect_t g_conn;
static int smc_call(SMCKeyData_t *in, SMCKeyData_t *out) {
    size_t sz = sizeof(SMCKeyData_t);
    kern_return_t kr = IOConnectCallStructMethod(g_conn, KERNEL_INDEX_SMC, in, sizeof(*in), out, &sz);
    return kr == KERN_SUCCESS ? 0 : -1;
}
static int smc_read(uint32_t key, SMCKeyData_keyInfo_t *info, uint8_t *bytes) {
    SMCKeyData_t in, out; memset(&in,0,sizeof in); memset(&out,0,sizeof out);
    in.key = key; in.data8 = SMC_CMD_READ_KEYINFO;
    if (smc_call(&in,&out)) return -1;
    *info = out.keyInfo;
    memset(&in,0,sizeof in); in.key = key; in.keyInfo = *info; in.data8 = SMC_CMD_READ_BYTES;
    if (smc_call(&in,&out)) return -1;
    memcpy(bytes, out.bytes, 32);
    return 0;
}
static double decode(uint32_t dt, const uint8_t *b, uint32_t size) {
    char t[5] = { (dt>>24)&0xff, (dt>>16)&0xff, (dt>>8)&0xff, dt&0xff, 0 };
    if (!strcmp(t,"fpe2")) return (double)((b[0]<<8)|b[1]) / 4.0;
    if (!strcmp(t,"sp78")) return (double)(int16_t)((b[0]<<8)|b[1]) / 256.0;
    if (!strcmp(t,"flt ")) { uint8_t r[4]={b[3],b[2],b[1],b[0]}; float f; memcpy(&f,r,4); return f; }
    if (!strcmp(t,"ui8 ")) return b[0];
    if (!strcmp(t,"ui16")) return (b[0]<<8)|b[1];
    if (!strcmp(t,"ui32")) return (double)((uint32_t)b[0]<<24|(uint32_t)b[1]<<16|(uint32_t)b[2]<<8|b[3]);
    if (!strcmp(t,"si8 ")) return (int8_t)b[0];
    if (!strcmp(t,"si16")) return (int16_t)((b[0]<<8)|b[1]);
    if (size==1) return b[0];
    return (b[0]<<8)|b[1];
}
int main(int argc, char **argv) {
    io_service_t svc = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"));
    if (!svc) { fprintf(stderr,"AppleSMC not found\n"); return 1; }
    if (IOServiceOpen(svc, mach_task_self(), 0, &g_conn) != KERN_SUCCESS) { fprintf(stderr,"open failed (try sudo)\n"); return 1; }
    if (argc > 1) {
        for (int i=1;i<argc;i++) {
            SMCKeyData_keyInfo_t info; uint8_t b[32]; memset(b,0,32);
            if (smc_read(str2key(argv[i]), &info, b)) { printf("%s ERROR\n", argv[i]); continue; }
            char t[5] = { (info.dataType>>24)&0xff,(info.dataType>>16)&0xff,(info.dataType>>8)&0xff,info.dataType&0xff,0 };
            printf("%-4s type=%-4s size=%u raw=", argv[i], t, info.dataSize);
            for (unsigned j=0;j<info.dataSize && j<16;j++) printf("%02x", b[j]);
            printf(" be=%.4f le=%.4f\n", decode(info.dataType,b,info.dataSize),
                   (info.dataSize==4 && !strcmp(t,"flt ")) ? ({ uint8_t r[4]={b[0],b[1],b[2],b[3]}; float f; memcpy(&f,r,4); f; }) : -1.0);
        }
        return 0;
    }
    // enumerate all keys
    SMCKeyData_t in,out; memset(&in,0,sizeof in);
    in.data8 = SMC_CMD_READ_INDEX; in.data32 = 0;
    if (smc_call(&in,&out)) { fprintf(stderr,"index 0 failed\n"); return 1; }
    uint32_t total = out.key;
    printf("total keys: %u\n", total);
    for (uint32_t i=0;i<total;i++) {
        memset(&in,0,sizeof in); memset(&out,0,sizeof out);
        in.data8 = SMC_CMD_READ_INDEX; in.data32 = i;
        if (smc_call(&in,&out)) continue;
        char ks[5]; key2str(out.key, ks);
        if (ks[0]!='F' && ks[0]!='T') continue;
        SMCKeyData_keyInfo_t info; uint8_t b[32]; memset(b,0,32);
        if (smc_read(out.key,&info,b)) continue;
        char t[5] = { (info.dataType>>24)&0xff,(info.dataType>>16)&0xff,(info.dataType>>8)&0xff,info.dataType&0xff,0 };
        printf("%-4s type=%-4s size=%u val=%.4f\n", ks, t, info.dataSize, decode(info.dataType,b,info.dataSize));
    }
    return 0;
}
