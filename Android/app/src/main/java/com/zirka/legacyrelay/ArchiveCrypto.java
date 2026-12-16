package com.zirka.legacyrelay;

import java.nio.*;
import java.nio.charset.StandardCharsets;
import java.security.SecureRandom;
import java.text.Normalizer;
import java.util.Arrays;
import org.bouncycastle.crypto.generators.Argon2BytesGenerator;
import org.bouncycastle.crypto.params.Argon2Parameters;
import org.bouncycastle.crypto.params.AEADParameters;
import org.bouncycastle.crypto.params.KeyParameter;
import org.bouncycastle.crypto.modes.ChaCha20Poly1305;
import org.bouncycastle.crypto.engines.ChaChaEngine;

/** MGSESSION2 / MGSPAY2 wire format, ported from Security/MGSessionV2.c. */
public final class ArchiveCrypto {
    static final int MAX=8388608, HEADER=68;
    static final byte[] MAGIC=bytes("MGSESSION2\0\0"), PAY=bytes("MGSPAY2\0");
    static final SecureRandom RNG=new SecureRandom();
    static byte[] bytes(String s){return s.getBytes(StandardCharsets.UTF_8);}
    static byte[] random(int n){byte[] b=new byte[n];RNG.nextBytes(b);return b;}
    static void wipe(byte[] b){if(b!=null)Arrays.fill(b,(byte)0);}
    static byte[] credentials(String username,String password){
        byte[] u=bytes(Normalizer.normalize(username,Normalizer.Form.NFC)), p=bytes(Normalizer.normalize(password,Normalizer.Form.NFC));
        try {if(u.length<1||u.length>256||p.length<1||p.length>1024)throw new IllegalArgumentException("Enter session credentials (not website credentials).");
            byte[] prefix=bytes("LegacyRelay.mgsession.v2.credentials\0");return ByteBuffer.allocate(prefix.length+8+u.length+p.length).put(prefix).putInt(u.length).put(u).putInt(p.length).put(p).array();
        }finally{wipe(u);wipe(p);}
    }
    static byte[] derive(byte[] c,byte[] salt){
        Argon2BytesGenerator gen=new Argon2BytesGenerator();gen.init(new Argon2Parameters.Builder(Argon2Parameters.ARGON2_id).withVersion(Argon2Parameters.ARGON2_VERSION_13).withIterations(3).withMemoryAsKB(65536).withParallelism(1).withSalt(salt).build());byte[] k=new byte[32];gen.generateBytes(c,k);return k;
    }
    // HChaCha20: core adds the input state, so subtract it to obtain HChaCha's permutation.
    static byte[] xchacha(boolean encrypt,byte[] key,byte[] nonce,byte[] ad,byte[] content)throws Exception{
        int[] in=new int[16], out=new int[16];ByteBuffer b=ByteBuffer.wrap(bytes("expand 32-byte k")).order(ByteOrder.LITTLE_ENDIAN);for(int i=0;i<4;i++)in[i]=b.getInt();b=ByteBuffer.wrap(key).order(ByteOrder.LITTLE_ENDIAN);for(int i=4;i<12;i++)in[i]=b.getInt();b=ByteBuffer.wrap(nonce).order(ByteOrder.LITTLE_ENDIAN);for(int i=12;i<16;i++)in[i]=b.getInt();
        ChaChaEngine.chachaCore(20,in,out);ByteBuffer k=ByteBuffer.allocate(32).order(ByteOrder.LITTLE_ENDIAN);for(int i:new int[]{0,1,2,3,12,13,14,15})k.putInt(out[i]-in[i]);byte[] sub=k.array(), iv=new byte[12];System.arraycopy(nonce,16,iv,4,8);Arrays.fill(in,0);Arrays.fill(out,0);
        try{ChaCha20Poly1305 a=new ChaCha20Poly1305();a.init(encrypt,new AEADParameters(new KeyParameter(sub),128,iv,ad));byte[] result=new byte[a.getOutputSize(content.length)];int n=a.processBytes(content,0,content.length,result,0);n+=a.doFinal(result,n);if(n!=result.length)throw new IllegalStateException("Cipher length");return result;}finally{wipe(sub);}
    }
    static byte[] seal(byte[] content,byte[] metadata,int kind,byte[] credential)throws Exception{
        if(kind<1||kind>3||metadata.length<1||metadata.length>4096||content.length<1||17L+metadata.length+content.length+16>MAX)throw new IllegalArgumentException("Invalid archive size");
        byte[] salt=random(16),nonce=random(24);byte[] plain=ByteBuffer.allocate(17+metadata.length+content.length).put(PAY).put((byte)kind).putInt(metadata.length).putInt(content.length).put(metadata).put(content).array();byte[] header=ByteBuffer.allocate(HEADER).put(MAGIC).put(new byte[]{2,1,1,1}).putInt(3).putInt(65536).put(salt).put(nonce).putInt(plain.length+16).array();byte[] key=null;
        try{key=derive(credential,salt);byte[] enc=xchacha(true,key,nonce,header,plain);return ByteBuffer.allocate(header.length+enc.length).put(header).put(enc).array();}finally{wipe(key);wipe(plain);}
    }
    static final class Opened { final int kind; final byte[] metadata,content; Opened(int k,byte[] m,byte[] c){kind=k;metadata=m;content=c;} }
    static Opened open(byte[] archive,byte[] credential)throws Exception{
        if(archive.length<102||archive.length>HEADER+MAX||!Arrays.equals(Arrays.copyOfRange(archive,0,12),MAGIC))throw new IllegalArgumentException("Not an MGSESSION2 archive");
        ByteBuffer b=ByteBuffer.wrap(archive);b.position(12);if(b.getInt()!=0x02010101||b.getInt()!=3||b.getInt()!=65536)throw new IllegalArgumentException("Unsupported archive parameters");byte[] salt=new byte[16],nonce=new byte[24];b.get(salt);b.get(nonce);if(b.getInt()!=archive.length-HEADER)throw new IllegalArgumentException("Invalid archive length");byte[] key=null,plain=null;
        try{key=derive(credential,salt);plain=xchacha(false,key,nonce,Arrays.copyOf(archive,HEADER),Arrays.copyOfRange(archive,HEADER,archive.length));ByteBuffer p=ByteBuffer.wrap(plain);byte[] magic=new byte[8];p.get(magic);int kind=p.get()&255,m=p.getInt(),c=p.getInt();if(!Arrays.equals(magic,PAY)||kind<1||kind>3||m<1||m>4096||c<1||m+(long)c!=p.remaining())throw new IllegalArgumentException("Invalid payload");byte[] md=new byte[m],data=new byte[c];p.get(md);p.get(data);return new Opened(kind,md,data);}finally{wipe(key);wipe(plain);}
    }
}
