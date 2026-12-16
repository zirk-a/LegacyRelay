package com.zirka.legacyrelay;

import java.io.*;
import java.net.*;
import java.nio.ByteBuffer;
import java.security.MessageDigest;
import java.util.Arrays;
import org.bouncycastle.crypto.digests.Blake2bDigest;
import org.bouncycastle.math.ec.rfc7748.X25519;

/** MGX1 sender: encrypted archive only, mutual comparison code required. */
final class DeviceTransfer implements AutoCloseable {
    interface Approval { boolean confirm(int code) throws Exception; void status(String text); }
    private volatile Socket socket;
    private volatile boolean cancelled;
    private static byte[] concat(byte[]... parts){int n=0;for(byte[] p:parts)n+=p.length;ByteBuffer b=ByteBuffer.allocate(n);for(byte[] p:parts)b.put(p);return b.array();}
    private static byte[] be(int n){return ByteBuffer.allocate(4).putInt(n).array();}
    private static byte[] derive(byte[] shared,String label,byte[] remote,byte[] local){Blake2bDigest d=new Blake2bDigest(shared,32,null,null);byte[] m=concat(ArchiveCrypto.bytes(label),remote,local);d.update(m,0,m.length);byte[] out=new byte[32];d.doFinal(out,0);return out;}
    private static byte[] hex(String s){if(!s.matches("[0-9a-f]{64}"))throw new IllegalArgumentException("Invalid pairing key");byte[] b=new byte[32];for(int i=0;i<32;i++)b[i]=(byte)Integer.parseInt(s.substring(i*2,i*2+2),16);return b;}
    private static void send(DataOutputStream out,byte[] key,String label,int seq,byte[] payload)throws Exception{byte[] nonce=ArchiveCrypto.random(24),ct=ArchiveCrypto.xchacha(true,key,nonce,concat(ArchiveCrypto.bytes(label),be(seq)),payload);out.writeInt(ct.length);out.write(nonce);out.write(ct);out.flush();}
    private static byte[] receive(DataInputStream in,byte[] key,String label,int seq,int limit)throws Exception{int n=in.readInt();if(n<17||n>limit+16)throw new IOException("Invalid pairing frame");byte[] nonce=new byte[24],ct=new byte[n];in.readFully(nonce);in.readFully(ct);return ArchiveCrypto.xchacha(false,key,nonce,concat(ArchiveCrypto.bytes(label),be(seq)),ct);}
    void run(String qr,String name,byte[] archive,Approval approval)throws Exception{
        String[] parts=qr.trim().split("\\|",-1);if(parts.length!=4||!parts[0].equals("mgx1")||!parts[1].matches("[0-9]{1,3}(\\.[0-9]{1,3}){3}")||!parts[2].matches("[0-9]{1,5}"))throw new IllegalArgumentException("Invalid Magnistra pairing code");
        int port=Integer.parseInt(parts[2]);if(port<1||port>65535)throw new IllegalArgumentException("Invalid port");byte[] ip=new byte[4];String[] octets=parts[1].split("\\.");for(int i=0;i<4;i++){int v=Integer.parseInt(octets[i]);if(v>255)throw new IllegalArgumentException("Invalid receiver address");ip[i]=(byte)v;}
        InetAddress address=InetAddress.getByAddress(ip);if(!address.isSiteLocalAddress()&&!address.isLinkLocalAddress()&&!address.isLoopbackAddress())throw new IllegalArgumentException("Receiver must be on the local network");
        if(!name.matches("[A-Za-z0-9_.-]{1,70}\\.mgsession")||archive.length<102||archive.length>8388676||!Arrays.equals(Arrays.copyOf(archive,12),ArchiveCrypto.MAGIC))throw new IllegalArgumentException("Encrypted archive required");
        byte[] remote=hex(parts[3]),sk=ArchiveCrypto.random(32),pk=new byte[32],shared=new byte[32],sendKey=null,receiveKey=null;try{
            X25519.scalarMultBase(sk,0,pk,0);if(!X25519.calculateAgreement(sk,0,remote,0,shared,0))throw new IOException("Invalid receiver key");
            byte[] hash=derive(shared,"MGX1SAS",remote,pk);int sas=(int)(Integer.toUnsignedLong(ByteBuffer.wrap(hash).getInt())%1000000);ArchiveCrypto.wipe(hash);sendKey=derive(shared,"MGX1S2R",remote,pk);receiveKey=derive(shared,"MGX1R2S",remote,pk);
            if(cancelled)throw new IOException("Cancelled");Socket s=new Socket();socket=s;s.connect(new InetSocketAddress(address,port),7000);s.setSoTimeout(32000);DataOutputStream out=new DataOutputStream(new BufferedOutputStream(s.getOutputStream()));DataInputStream in=new DataInputStream(new BufferedInputStream(s.getInputStream()));out.write(ArchiveCrypto.bytes("MGX1"));out.write(pk);out.flush();
            if(!approval.confirm(sas)||cancelled)throw new IOException("Pairing not confirmed");approval.status("Waiting for Magnistra…");if(!Arrays.equals(receive(in,receiveKey,"MGX1-ALLOW",0,8),new byte[]{'A'}))throw new IOException("Receiver did not approve");
            byte[] filename=ArchiveCrypto.bytes(name);byte[] meta=concat(ArchiveCrypto.bytes("FILE"),be(archive.length),MessageDigest.getInstance("SHA-256").digest(archive),new byte[]{(byte)filename.length},filename);send(out,sendKey,"MGX1-META",0,meta);approval.status("Sending encrypted file…");
            for(int offset=0,seq=0;offset<archive.length;offset+=16384,seq++){if(cancelled)throw new IOException("Cancelled");send(out,sendKey,"MGX1-DATA",seq,Arrays.copyOfRange(archive,offset,Math.min(offset+16384,archive.length)));}
            if(!Arrays.equals(receive(in,receiveKey,"MGX1-RESULT",0,8),new byte[]{'K'}))throw new IOException("Receiver did not verify archive");
        }finally{close();ArchiveCrypto.wipe(sk);ArchiveCrypto.wipe(shared);ArchiveCrypto.wipe(sendKey);ArchiveCrypto.wipe(receiveKey);}
    }
    public void close(){cancelled=true;Socket s=socket;if(s!=null)try{s.close();}catch(IOException ignored){}}
}
