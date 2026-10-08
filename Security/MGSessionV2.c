#include <stdint.h>
#include <stdlib.h>
#include <stddef.h>
#include <string.h>

extern int sodium_init(void);
extern void sodium_memzero(void *, size_t);
extern void randombytes_buf(void *, size_t);
extern int crypto_pwhash_alg_argon2id13(void);
extern int crypto_pwhash(unsigned char *, unsigned long long, const char *, unsigned long long, const unsigned char *, unsigned long long, size_t, int);
extern int crypto_aead_xchacha20poly1305_ietf_encrypt(unsigned char *, unsigned long long *, const unsigned char *, unsigned long long, const unsigned char *, unsigned long long, const unsigned char *, const unsigned char *, const unsigned char *);
extern int crypto_aead_xchacha20poly1305_ietf_decrypt(unsigned char *, unsigned long long *, unsigned char *, const unsigned char *, unsigned long long, const unsigned char *, unsigned long long, const unsigned char *, const unsigned char *);

#define MG_HEADER 68u
#define MG_TAG 16u
#define MG_MAX_CONTENT 8388608u
#define MG_MAX_CIPHERTEXT 8388608u
#define MG_MAX_METADATA 4096u
#define MG_MEMORY (64u*1024u*1024u)
#define MG_OPS 3u
static const unsigned char magic[12] = {'M','G','S','E','S','S','I','O','N','2',0,0};
static const unsigned char payload_magic[8] = {'M','G','S','P','A','Y','2',0};

static void be32(unsigned char *p, uint32_t n) {p[0]=(unsigned char)(n>>24);p[1]=(unsigned char)(n>>16);p[2]=(unsigned char)(n>>8);p[3]=(unsigned char)n;}
static uint32_t from_be32(const unsigned char *p) {return ((uint32_t)p[0]<<24)|((uint32_t)p[1]<<16)|((uint32_t)p[2]<<8)|p[3];}

int mg_session_v2_is_encrypted(const unsigned char *src,size_t length) {
    return src != NULL && length >= MG_HEADER && memcmp(src,magic,12)==0;
}

void mg_session_v2_release(void *p,size_t length) {
    if(p != NULL) {sodium_memzero(p,length); free(p);}
}

static int validate_credential(const unsigned char *credential,size_t n) {
    return credential != NULL && n >= 47 && n <= 1325;
}

static int key_for(const unsigned char *credential,size_t n,const unsigned char *salt,unsigned char key[32]) {
    if(!validate_credential(credential,n))return -1;
    return crypto_pwhash(key,32,(const char *)credential,(unsigned long long)n,salt,MG_OPS,MG_MEMORY,crypto_pwhash_alg_argon2id13());
}

int mg_session_v2_seal(const unsigned char *content,size_t content_len,
    const unsigned char *metadata,size_t metadata_len,int kind,
    const unsigned char *credential,size_t credential_len,
    unsigned char **result,size_t *result_len) {
    if(result == NULL || result_len == NULL) return -1;
    *result=NULL; *result_len=0;
    if(sodium_init()<0 || content==NULL || metadata==NULL ||
       !validate_credential(credential,credential_len) || kind<1 || kind>3 ||
       content_len>MG_MAX_CONTENT || metadata_len>MG_MAX_METADATA ||
       content_len==0 || metadata_len==0 ||
       content_len>UINT32_MAX || metadata_len>UINT32_MAX) return -1;
    size_t plain_len=17u+metadata_len+content_len;
    if(plain_len>MG_MAX_CONTENT+MG_MAX_METADATA+17u)return -1;
    if(plain_len+MG_TAG>MG_MAX_CIPHERTEXT)return -1;
    size_t total=MG_HEADER+plain_len+MG_TAG;
    unsigned char *buffer=(unsigned char *)malloc(total);
    unsigned char *plain=(unsigned char *)malloc(plain_len);
    if(!buffer || !plain){free(buffer);free(plain);return -1;}
    memcpy(buffer,magic,12);
    buffer[12]=2; buffer[13]=1; buffer[14]=1; buffer[15]=1;
    be32(buffer+16,MG_OPS);be32(buffer+20,MG_MEMORY/1024u);
    randombytes_buf(buffer+24,16);
    randombytes_buf(buffer+40,24);
    be32(buffer+64,(uint32_t)(plain_len+MG_TAG));
    memcpy(plain,payload_magic,8);
    plain[8]=(unsigned char)kind;
    be32(plain+9,(uint32_t)metadata_len);
    be32(plain+13,(uint32_t)content_len);
    memcpy(plain+17,metadata,metadata_len);
    memcpy(plain+17+metadata_len,content,content_len);
    unsigned char key[32]={0};
    int rc=key_for(credential,credential_len,buffer+24,key);
    unsigned long long written=0;
    if(rc==0){
        rc=crypto_aead_xchacha20poly1305_ietf_encrypt(buffer+MG_HEADER,&written,plain,(unsigned long long)plain_len,buffer,MG_HEADER,NULL,buffer+40,key);
    }
    sodium_memzero(key,sizeof(key));
    sodium_memzero(plain,plain_len);free(plain);
    if(rc!=0 || written!=(unsigned long long)(plain_len+MG_TAG)){
        mg_session_v2_release(buffer,total);return -1;
    }
    *result=buffer;*result_len=total;
    return 0;
}

int mg_session_v2_open(const unsigned char *archive,size_t archive_len,
    const unsigned char *credential,size_t credential_len,
    unsigned char **content,size_t *content_len,
    unsigned char **metadata,size_t *metadata_len,int *kind) {
    if(!content || !content_len || !metadata || !metadata_len || !kind)return -1;
    *content=NULL;*metadata=NULL;*content_len=0;*metadata_len=0;*kind=0;
    if(sodium_init()<0 || !validate_credential(credential,credential_len) ||
       archive==NULL || archive_len<MG_HEADER+MG_TAG+17u ||
       archive_len>MG_HEADER+MG_MAX_CIPHERTEXT ||
       memcmp(archive,magic,12)!=0 || archive[12]!=2 || archive[13]!=1 ||
       archive[14]!=1 || archive[15]!=1 || from_be32(archive+16)!=MG_OPS ||
       from_be32(archive+20)!=MG_MEMORY/1024u ||
       from_be32(archive+64)!=(uint32_t)(archive_len-MG_HEADER))return -1;
    size_t len=archive_len-MG_HEADER-MG_TAG;
    unsigned char *plain=(unsigned char *)malloc(len);
    if(plain==NULL)return -1;
    unsigned char key[32]={0};
    int rc=key_for(credential,credential_len,archive+24,key);
    unsigned long long decoded=0;
    if(rc==0){
        rc=crypto_aead_xchacha20poly1305_ietf_decrypt(plain,&decoded,NULL,archive+MG_HEADER,(unsigned long long)(archive_len-MG_HEADER),archive,MG_HEADER,archive+40,key);
    }
    sodium_memzero(key,sizeof(key));
    if(rc || decoded!=len || len<17 || memcmp(plain,payload_magic,8)!=0 || plain[8]<1 || plain[8]>3){
        mg_session_v2_release(plain,len);return -1;
    }
    const size_t mdlen=from_be32(plain+9);
    const size_t datalen=from_be32(plain+13);
    if(mdlen==0 || mdlen>MG_MAX_METADATA || datalen==0 || datalen>MG_MAX_CONTENT ||
       mdlen+datalen!=len-17u){mg_session_v2_release(plain,len);return -1;}
    unsigned char *out_md=(unsigned char *)malloc(mdlen);
    unsigned char *out_data=(unsigned char *)malloc(datalen);
    if(!out_md || !out_data){free(out_md);free(out_data);mg_session_v2_release(plain,len);return -1;}
    memcpy(out_md,plain+17,mdlen);
    memcpy(out_data,plain+17+mdlen,datalen);
    *kind=plain[8];
    *metadata=out_md;*metadata_len=mdlen;
    *content=out_data;*content_len=datalen;
    mg_session_v2_release(plain,len);
    return 0;
}
