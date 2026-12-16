package com.zirka.legacyrelay;
import java.nio.file.*;
public class TransferTest{public static void main(String[] args)throws Exception{new DeviceTransfer().run(args[0],"MagnistraSession.mgsession",Files.readAllBytes(Path.of(args[1])),new DeviceTransfer.Approval(){public boolean confirm(int code){System.out.println("SAS="+code);System.out.flush();return true;} public void status(String s){System.out.println(s);}});System.out.println("TRANSFER_OK");}}
