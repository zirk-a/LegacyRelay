/* MGX1 sender for LegacyRelay -> an iOS 5+ receiver (Magnistra, OldSnap).
 * No access to the device's session database; sends only user-selected files.
 * One connection, cryptographic user confirmation on both endpoints, no automatic login.
 */
#include <stdint.h>
#include <stddef.h>
#include <stdlib.h>
#include <string.h>
#include <stdio.h>
#include <unistd.h>
#include <errno.h>
#include <time.h>
#include <pthread.h>
#include <sys/socket.h>
#include <poll.h>
#include <net/if.h>
#include <sys/stat.h>
#include <fcntl.h>
#include <netinet/in.h>
#include <arpa/inet.h>
#ifdef __APPLE__
#include <CommonCrypto/CommonDigest.h>
#else
#include <openssl/sha.h>
#define CC_SHA256_CTX SHA256_CTX
#define CC_SHA256_Init SHA256_Init
#define CC_SHA256_Update SHA256_Update
#define CC_SHA256_Final SHA256_Final
#endif
extern int sodium_init(void);
extern void randombytes_buf(void *,size_t);
extern void sodium_memzero(void *,size_t);
extern int crypto_scalarmult_curve25519_base(unsigned char *,const unsigned char *);
extern int crypto_scalarmult_curve25519(unsigned char *,const unsigned char *,const unsigned char *);
extern int crypto_generichash(unsigned char *,size_t,const unsigned char *,unsigned long long,const unsigned char *,size_t);
extern int crypto_aead_xchacha20poly1305_ietf_encrypt(unsigned char *,unsigned long long *,const unsigned char *,unsigned long long,const unsigned char *,unsigned long long,const unsigned char *,const unsigned char *,const unsigned char *);
extern int crypto_aead_xchacha20poly1305_ietf_decrypt(unsigned char *,unsigned long long *,unsigned char *,const unsigned char *,unsigned long long,const unsigned char *,unsigned long long,const unsigned char *,const unsigned char *);
#define MAX_FILE (16u*1024u*1024u)
#define CHUNK 16384u
#define FRAME (CHUNK+16u)
static pthread_mutex_t lock=PTHREAD_MUTEX_INITIALIZER;
static pthread_t thread;
static int active=0, started=0, state=0, decision=0, sock=-1, cancel=0;
static uint32_t sas=0;
static char error_text[320], selected_path[1024], target_ip[INET_ADDRSTRLEN];
static uint8_t target_key[32];static uint16_t target_port;
static uint32_t frombe(const uint8_t *b){return ((uint32_t)b[0]<<24)|((uint32_t)b[1]<<16)|((uint32_t)b[2]<<8)|b[3];}
static void tobe(uint8_t *b,uint32_t n){b[0]=n>>24;b[1]=n>>16;b[2]=n>>8;b[3]=n;}
static int aborting(void){pthread_mutex_lock(&lock);int x=cancel;pthread_mutex_unlock(&lock);return x;}
static void status(int s,const char *msg){pthread_mutex_lock(&lock);state=s;if(msg)snprintf(error_text,sizeof error_text,"%s",msg);pthread_mutex_unlock(&lock);}
static int tx(int fd,const uint8_t *bytes,size_t count){while(count){if(aborting())return -1;ssize_t n=send(fd,bytes,count,0);if(n>0){count-=n;bytes+=n;}else if(n<0&&(errno==EINTR||errno==EWOULDBLOCK||errno==EAGAIN))continue;else return -1;}return 0;}
static int rx(int fd,uint8_t *bytes,size_t count,int seconds){time_t end=time(NULL)+seconds;while(count){if(aborting()||time(NULL)>end)return -1;ssize_t n=recv(fd,bytes,count,0);if(n>0){count-=n;bytes+=n;}else if(n<0&&(errno==EINTR||errno==EWOULDBLOCK||errno==EAGAIN))continue;else return -1;}return 0;}
static int enc(int fd,const uint8_t key[32],const char *name,uint32_t seq,const uint8_t *plain,size_t len){
 if(len>CHUNK)return -1;uint8_t nonce[24],cipher[FRAME],h[4],ad[32];unsigned long long clen=0;
 size_t n=strlen(name);if(n>25)return -1;memcpy(ad,name,n);tobe(ad+n,seq);randombytes_buf(nonce,24);
 if(crypto_aead_xchacha20poly1305_ietf_encrypt(cipher,&clen,plain,len,ad,n+4,NULL,nonce,key))return -1;
 tobe(h,(uint32_t)clen);int ok=tx(fd,h,4)||tx(fd,nonce,24)||tx(fd,cipher,clen);sodium_memzero(cipher,sizeof cipher);return ok?-1:0;
}
static int dec(int fd,const uint8_t key[32],const char *name,uint32_t seq,uint8_t *plain,size_t max,size_t *len){
 uint8_t h[4],nonce[24],cipher[FRAME],ad[32];unsigned long long plen=0;
 if(rx(fd,h,4,32)||rx(fd,nonce,24,32))return -1;uint32_t n=frombe(h);if(n<17||n>FRAME||n>max+16)return -1;
 if(rx(fd,cipher,n,32))return -1;size_t k=strlen(name);if(k>25)return -1;memcpy(ad,name,k);tobe(ad+k,seq);
 int res=crypto_aead_xchacha20poly1305_ietf_decrypt(plain,&plen,NULL,cipher,n,ad,k+4,nonce,key);
 sodium_memzero(cipher,sizeof cipher);if(res||plen>max)return -1;*len=(size_t)plen;return 0;
}
/* One attempt. Returns the socket, or -1 with the reason in *why. Never blocks for long: stop must stay quick. */
static int dial(const struct sockaddr *peer,socklen_t size,int wifi_only,int quarters,int *why){
 int fd=socket(peer->sa_family,SOCK_STREAM,0);if(fd<0){*why=errno;return -1;}
 int fl=fcntl(fd,F_GETFL,0);
 if(fl<0||fcntl(fd,F_SETFL,fl|O_NONBLOCK)<0){*why=errno;close(fd);return -1;}
#ifdef IP_BOUND_IF
 if(wifi_only&&peer->sa_family==AF_INET){unsigned en0=if_nametoindex("en0");if(en0)setsockopt(fd,IPPROTO_IP,IP_BOUND_IF,&en0,sizeof en0);} /* past a VPN */
#else
 (void)wifi_only;
#endif
 if(connect(fd,peer,size)<0&&errno!=EINPROGRESS){*why=errno;close(fd);return -1;}
 int ready=0;for(int i=0;i<quarters&&!ready&&!aborting();i++){struct pollfd w={fd,POLLOUT,0};ready=poll(&w,1,250)>0;}
 int err=0;socklen_t n=sizeof err;
 if(!ready)err=ETIMEDOUT;else if(getsockopt(fd,SOL_SOCKET,SO_ERROR,&err,&n)<0)err=errno;
 if(!err&&fcntl(fd,F_SETFL,fl)<0)err=errno;
 if(err){*why=err;close(fd);return -1;}
 struct timeval tv={1,0};setsockopt(fd,SOL_SOCKET,SO_RCVTIMEO,&tv,sizeof tv);setsockopt(fd,SOL_SOCKET,SO_SNDTIMEO,&tv,sizeof tv);
#ifdef SO_NOSIGPIPE
 int quiet=1;setsockopt(fd,SOL_SOCKET,SO_NOSIGPIPE,&quiet,sizeof quiet);
#endif
 return fd;
}
/* iOS refuses the first attempts while its Local Network question is on screen: keep trying for a while. */
static int connection(const char *ip,uint16_t port,int *why){
 struct sockaddr_in peer;memset(&peer,0,sizeof peer);peer.sin_family=AF_INET;peer.sin_port=htons(port);
 if(inet_pton(AF_INET,ip,&peer.sin_addr)!=1){*why=EINVAL;return -1;}
 time_t end=time(NULL)+22;*why=ETIMEDOUT;
 for(int turn=0;!aborting()&&time(NULL)<end;turn++){
  int fd=dial((struct sockaddr*)&peer,sizeof peer,turn&1,20,why);if(fd>=0)return fd;
  if(*why==ECONNREFUSED)return -1; /* the iPhone answered: that code is no longer valid */
  for(int i=0;i<10&&!aborting();i++)usleep(100000);
 }
 return -1;
}
static void explain(const char *ip,int why){
 char m[320];
 if(why==ECONNREFUSED)snprintf(m,sizeof m,"The older iPhone answered, but this pairing is no longer open. Go back and start again on both devices.");
 else if(why==EHOSTDOWN)snprintf(m,sizeof m,"The older iPhone does not answer at %s (error %d). On a Personal Hotspot, turn the hotspot off and on, reconnect both devices and try again.",ip,why);
 else if(why==ETIMEDOUT)snprintf(m,sizeof m,"No answer from %s. Use the same Wi-Fi on both devices, keep the older iPhone's screen on, and try with VPNs off.",ip);
 else snprintf(m,sizeof m,"This iPhone blocked the connection to %s (error %d). Open Settings > Privacy & Security > Local Network and turn on LegacyRelay, then try again.",ip,why);
 status(-1,m);
}
static int parse(const char *s){
 if(!s||strncmp(s,"mgx1|",5))return -1;
 size_t size=strlen(s);if(size>175||size<80||strchr(s,'\n')||strchr(s,'\r'))return -1;
 char ip[40];unsigned long port=0;char hex[65];int consumed=0;
 if(sscanf(s,"mgx1|%39[^|]|%lu|%64[0-9a-f]%n",ip,&port,hex,&consumed)!=3||(size_t)consumed!=size||strlen(hex)!=64||port==0||port>65535)return -1;
 struct in_addr a;if(inet_pton(AF_INET,ip,&a)!=1)return -1;
 for(int i=0;i<32;i++){unsigned x;if(sscanf(hex+i*2,"%2x",&x)!=1)return -1;target_key[i]=(uint8_t)x;}
 snprintf(target_ip,sizeof target_ip,"%s",ip);target_port=(uint16_t)port;return 0;
}
static int send_file(int fd,const uint8_t ksend[32],const uint8_t krecv[32]){
 int f=open(selected_path,O_RDONLY);if(f<0)return -1;struct stat st;
 if(fstat(f,&st)||!S_ISREG(st.st_mode)||st.st_size<1||st.st_size>MAX_FILE){close(f);return -1;}
 const char *name=strrchr(selected_path,'/');name=name?name+1:selected_path;
 size_t namelen=strlen(name);if(namelen<10||namelen>80||strcmp(name+namelen-10,".mgsession")){close(f);return -1;}
 for(size_t i=0;i<namelen;i++)if((unsigned char)name[i]<32||(unsigned char)name[i]>126||name[i]=='/'||name[i]=='\\'){close(f);return -1;}
 CC_SHA256_CTX ctx;CC_SHA256_Init(&ctx);uint8_t buf[CHUNK];ssize_t n;off_t seen=0;
 while((n=read(f,buf,sizeof buf))>0){CC_SHA256_Update(&ctx,buf,(unsigned)n);seen+=n;}
 if(n<0||seen!=st.st_size){close(f);return -1;}
 uint8_t meta[256];memcpy(meta,"FILE",4);tobe(meta+4,(uint32_t)seen);CC_SHA256_Final(meta+8,&ctx);meta[40]=(uint8_t)namelen;memcpy(meta+41,name,namelen);
 if(lseek(f,0,SEEK_SET)!=0||enc(fd,ksend,"MGX1-META",0,meta,41+namelen)){close(f);return -1;}
 status(4,NULL);uint32_t seq=0;
 while((n=read(f,buf,sizeof buf))>0){if(enc(fd,ksend,"MGX1-DATA",seq++,buf,(size_t)n)){close(f);return -1;}}
 close(f);sodium_memzero(buf,sizeof buf);if(n<0)return -1;
 uint8_t result[8];size_t got=0;
 if(dec(fd,krecv,"MGX1-RESULT",0,result,sizeof result,&got)||got!=1||result[0]!='K')return -1;
 return 0;
}
static void *worker(void *ignored){(void)ignored;uint8_t sk[32],pk[32],shared[32],keys[32],keyr[32],hash[32],mix[80];int fd=-1,why=0;
 if(sodium_init()<0){status(-1,"Cryptography unavailable");goto finished;}
 fd=connection(target_ip,target_port,&why);if(fd<0){explain(target_ip,why);goto finished;}
 pthread_mutex_lock(&lock);sock=fd;pthread_mutex_unlock(&lock);
 randombytes_buf(sk,32);if(crypto_scalarmult_curve25519_base(pk,sk)||crypto_scalarmult_curve25519(shared,sk,target_key)){
  status(-1,"Invalid receiver key");goto finished;
 }
 uint8_t hello[36];memcpy(hello,"MGX1",4);memcpy(hello+4,pk,32);
 if(tx(fd,hello,sizeof hello)){status(-1,"Pairing handshake failed");goto finished;}
 memcpy(mix,"MGX1SAS",7);memcpy(mix+7,target_key,32);memcpy(mix+39,pk,32);
 if(crypto_generichash(hash,32,mix,71,shared,32)){status(-1,"Unable to verify pairing");goto finished;}
 pthread_mutex_lock(&lock);sas=frombe(hash)%1000000;pthread_mutex_unlock(&lock);
 memcpy(mix,"MGX1S2R",7);memcpy(mix+7,target_key,32);memcpy(mix+39,pk,32);
 if(crypto_generichash(keys,32,mix,71,shared,32)){status(-1,"Key derivation failed");goto finished;}
 memcpy(mix,"MGX1R2S",7);memcpy(mix+7,target_key,32);memcpy(mix+39,pk,32);
 if(crypto_generichash(keyr,32,mix,71,shared,32)){status(-1,"Key derivation failed");goto finished;}
 sodium_memzero(sk,32);sodium_memzero(shared,32);
 status(2,NULL);time_t deadline=time(NULL)+25;int go=0;
 while(!aborting()&&time(NULL)<deadline){pthread_mutex_lock(&lock);go=decision;pthread_mutex_unlock(&lock);if(go)break;usleep(100000);}
 if(go!=1){status(-1,"Pairing not confirmed on LegacyRelay");goto finished;}
 status(3,NULL);uint8_t allow[8];size_t got=0;
 if(dec(fd,keyr,"MGX1-ALLOW",0,allow,sizeof allow,&got)||got!=1||allow[0]!='A'){status(-1,"The older iPhone did not accept the code");goto finished;}
 if(send_file(fd,keys,keyr)){status(-1,"The older iPhone did not confirm the file. Check the message on its screen.");goto finished;}
 status(5,"Session received");
 finished:
 sodium_memzero(sk,32);sodium_memzero(shared,32);sodium_memzero(keys,32);sodium_memzero(keyr,32);
 if(fd>=0){shutdown(fd,SHUT_RDWR);close(fd);}
 pthread_mutex_lock(&lock);sock=-1;active=0;pthread_mutex_unlock(&lock);return NULL;
}
/* Exported C functions; callable from Swift via @_silgen_name. */
int mgx_sender_start(const char *qr,const char *path){
 if(!path||!qr||strlen(path)>1000)return -1;
 pthread_mutex_lock(&lock);int busy=started;pthread_mutex_unlock(&lock);if(busy)return -2;
 if(parse(qr))return -3;
 pthread_mutex_lock(&lock);snprintf(selected_path,sizeof selected_path,"%s",path);error_text[0]=0;cancel=0;decision=0;sas=0;state=1;started=1;active=1;sock=-1;pthread_mutex_unlock(&lock);
 if(pthread_create(&thread,NULL,worker,NULL)){pthread_mutex_lock(&lock);started=0;active=0;state=-1;pthread_mutex_unlock(&lock);return -4;}
 return 0;
}
void mgx_sender_decide(int accepted){pthread_mutex_lock(&lock);if(state==2&&active)decision=accepted?1:-1;pthread_mutex_unlock(&lock);}
int mgx_sender_state(void){pthread_mutex_lock(&lock);int s=state;pthread_mutex_unlock(&lock);return s;}
unsigned mgx_sender_sas(void){pthread_mutex_lock(&lock);unsigned v=sas;pthread_mutex_unlock(&lock);return v;}
void mgx_sender_message(char *out,size_t cap){if(!out||cap==0)return;pthread_mutex_lock(&lock);snprintf(out,cap,"%s",error_text);pthread_mutex_unlock(&lock);}
void mgx_sender_stop(void){
 pthread_mutex_lock(&lock);int join=started;cancel=1;int fd=sock;pthread_mutex_unlock(&lock);
 if(!join)return;if(fd>=0)shutdown(fd,SHUT_RDWR);pthread_join(thread,NULL);
 pthread_mutex_lock(&lock);started=0;active=0;state=0;decision=0;cancel=0;pthread_mutex_unlock(&lock);
}
