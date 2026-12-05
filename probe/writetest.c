#include <stdio.h>
#include <stdint.h>
#include <string.h>
#include <stdlib.h>
#include <IOKit/IOKitLib.h>
typedef struct { char major,minor,build,reserved[1]; uint16_t release; } V;
typedef struct { uint16_t version,length; uint32_t cpu,gpu,mem; } P;
typedef struct { uint32_t dataSize,dataType; char attrs; } KI;
typedef char B[32];
typedef struct { uint32_t key; V vers; P pl; KI info; char result,status,data8; uint32_t data32; B bytes; } KD;
static io_connect_t c;
static int call(KD*i,KD*o){size_t s=sizeof(KD);return IOConnectCallStructMethod(c,2,i,sizeof(*i),o,&s)?-1:0;}
static uint32_t k2u(const char*s){return (uint32_t)(uint8_t)s[0]<<24|(uint32_t)(uint8_t)s[1]<<16|(uint32_t)(uint8_t)s[2]<<8|(uint8_t)s[3];}
static int rd(uint32_t key,KI*info,uint8_t*b){KD i,o;memset(&i,0,sizeof i);i.key=key;i.data8=9;if(call(&i,&o)||o.result)return -1;*info=o.info;memset(&i,0,sizeof i);i.key=key;i.info=*info;i.data8=5;if(call(&i,&o)||o.result)return -1;memcpy(b,o.bytes,32);return 0;}
static int wr(uint32_t key,const uint8_t*b,uint32_t size){KI info;uint8_t cur[32];if(rd(key,&info,cur))return -1;if(info.dataSize!=size)return -2;KD i,o;memset(&i,0,sizeof i);i.key=key;i.info=info;i.data8=6;memcpy(i.bytes,b,size);if(call(&i,&o))return -3;return o.result;}
int main(int argc,char**argv){
 io_service_t s=IOServiceGetMatchingService(kIOMainPortDefault,IOServiceMatching("AppleSMC"));
 if(!s||IOServiceOpen(s,mach_task_self(),0,&c)){printf("open failed\n");return 1;}
 float v=atof(argv[1]); uint32_t k=k2u(argv[2]); uint8_t b[4]; memcpy(b,&v,4);
 KI info;uint8_t cur[32]; if(rd(k,&info,cur)){printf("read keyinfo failed\n");return 1;}
 printf("key %s type=%08x size=%u\n",argv[2],info.dataType,info.dataSize);
 int r=wr(k,b,4); printf("write %.1f -> result=%d\n",v,r);
 float after; memcpy(&after,cur,4); printf("before=%.1f\n",after);
 return 0;}
