package com.xd.xdial.android;

public final class CountryObservationTest {
 private static void check(boolean ok){if(!ok)throw new AssertionError();}
 public static void main(String[] args){
  CountryObservation c=new CountryObservation();
  c.select(1,"wlan0:gw","home",1);
  check(c.needsProbe());
  c.record("");
  check(c.needsProbe());
  c.record("");
  for(int i=0;i<100;i++){
   c.select(1,"wlan0:gw","home",1);
   c.ready();
   check(!c.needsProbe());
  }
  c.select(1,"wlan0:gw","home",2);
  check(c.needsProbe());
  c.record("CN");
  check(!c.needsProbe());
  c.ready();
  check(c.needsProbe());
  c.record("");
  c.ready();
  check(!c.needsProbe()&&c.country().equals("CN"));
  c.select(1,"wlan0:gw","other",2);
  check(c.needsProbe()&&c.country().isEmpty());
  c.record("JP");c.ready();c.record("HK");
  check(c.country().equals("HK")&&!c.needsProbe());
  c.select(2,"wlan0:gw","other",2);
  check(c.needsProbe()&&c.country().isEmpty());
  c.record("JP");
  c.select(2,"wlan0:gw2","other",2);
  check(c.needsProbe()&&c.country().isEmpty());
 }
}
