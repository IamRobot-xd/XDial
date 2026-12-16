package com.xd.xdial.android;

/** At most two completed probes per network/mode. Worker thread only.
 * Callback revisions guard in-flight requests, not the lifetime of a result. */
final class CountryObservation {
 private long network,mode;
 private String path="",ssid="",code="";
 private int attempts;
 private boolean refresh;

 void select(long handle,String route,String name,long selection){
  if(network==handle&&mode==selection&&path.equals(route)&&ssid.equals(name))return;
  clear();
  network=handle;path=route;ssid=name;mode=selection;
 }

 void record(String result){
  attempts++;
  refresh=false;
  if(!result.isEmpty())code=result;
 }

 void ready(){refresh=!code.isEmpty()&&attempts==1;}
 boolean needsProbe(){return attempts<2&&(code.isEmpty()||refresh);}
 String country(){return code;}
 void clear(){attempts=0;refresh=false;code=path=ssid="";network=mode=0;}
}
