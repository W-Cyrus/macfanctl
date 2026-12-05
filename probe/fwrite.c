#include <stdio.h>
#include <stdint.h>
#include <string.h>
#include <stdlib.h>
#include <unistd.h>
#include <IOKit/IOKitLib.h>
typedef struct { char major,minor,build,reserved[1]; uint16_t release; } V;
typedef struct { uint16_t version,length; uint32_t cpu,gpu,mem; } P;
typedef struct { uint32_t dataSize,dataType; char attrs; } KI;
typedef char B[32];
typedef struct { uint32_t key; V vers; P pl; KI info; char result,status,data8; uint32_t data32; B bytes; } KD;
static io_connect_t c;
static int call(KD*i,KD*o){size_t s=sizeof(KD);kern_return_t kr=IOConnectCallStructMethod(c,2,i,sizeof(*i),o,&s);if(kr)return (int)kr;return o->result;}
static uint32_t k2u(const char*s){return (uint32_t)(uint8_t)s[0]<<24|(uint32_t)(uint8_t)s[1]<<16|(uint32_t)(uint8_t)s[2]<<8|(uint8_t)s[3];}
static int rd(uint32_t key,KI*info,uint8_t*b){KD i,o;memset(&i,0,sizeof i);i.key=key;i.data8=9;int r=call(&i,&o);if(r)return r;*info=o.info;memset(&i,0,sizeof i);i.key=key;i.info=*info;i.data8=5;r=call(&i,&o);if(r)return r;memcpy(b,o.bytes,32);return 0;}
static int wr(uint32_t key,const uint8_t*b,uint32_t size){KI info;uint8_t cur[32];int r=rd(key,&info,cur);if(r)return r;if(info.dataSize!=size)return -2;KD i,o;memset(&i,0,sizeof i);i.key=key;i.info=info;i.data8=6;memcpy(i.bytes,b,size);r=call(&i,&o);if(r)return r;return o.result;}
static float rdf(const char*k){KI i;uint8_t b[32];if(rd(k2u(k),&i,b))return -999;float f;memcpy(&f,b,4);return f;}
static int rdu8(const char*k){KI i;uint8_t b[32];if(rd(k2u(k),&i,b))return -1;return b[0];}
static int wru8(const char*k,uint8_t v){return wr(k2u(k),&v,1);}
static int wrf(const char*k,float v){return wr(k2u(k),(uint8_t*)&v,4);}
int main(int argc,char**argv){
 io_service_t s=IOServiceGetMatchingService(kIOMainPortDefault,IOServiceMatching("AppleSMC"));
 if(!s||IOServiceOpen(s,mach_task_self(),0,&c)){printf("open failed\n");return 1;}
 printf("uid=%d\n",getuid());
 printf("before: F0Md=%d F0Tg=%.0f F0Ac=%.0f | F1Md=%d F1Tg=%.0f F1Ac=%.0f\n",
  rdu8("F0Md"),rdf("F0Tg"),rdf("F0Ac"),rdu8("F1Md"),rdf("F1Tg"),rdf("F1Ac"));
 float target=atof(argv[1]);
 printf("write mode -> %d\n", wru8("F0Md",1)); printf("write F0Tg -> %d\n", wrf("F0Tg",target));
 printf("write mode -> %d\n", wru8("F1Md",1)); printf("write F1Tg -> %d\n", wrf("F1Tg",target));
 sleep(5);
 printf("after:  F0Md=%d F0Tg=%.0f F0Ac=%.0f | F1Md=%d F1Tg=%.0f F1Ac=%.0f\n",
  rdu8("F0Md"),rdf("F0Tg"),rdf("F0Ac"),rdu8("F1Md"),rdf("F1Tg"),rdf("F1Ac"));
 printf("restore auto -> %d / %d\n", wru8("F0Md",0), wru8("F1Md",0));
 return 0;}
