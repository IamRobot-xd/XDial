package com.xd.xdial.android;

public final class UnderlayAttemptTest {
 private static void check(boolean condition,String event){if(!condition)throw new AssertionError(event);}

 public static void main(String[] args){
  UnderlayAttempt<String,String> attempt=new UnderlayAttempt<>();
  check(!attempt.changed(null),"no attempt yet: nothing to compare");
  check(attempt.network()==null,"no attempt network yet");

  attempt.begin("cellular","rmnet_data3 v4+v6");
  check("cellular".equals(attempt.network()),"attempt keeps its network");
  check(!attempt.changed("rmnet_data3 v4+v6"),"same network, same links: a real failure stays terminal");
  check(attempt.changed(null),"network lost during the dial");
  check(attempt.changed("rmnet_data3 v6"),"links changed during the dial");

  check(UnderlayAttempt.retryable(false,true),"terminal-looking error after Underlay change is retried");
  check(UnderlayAttempt.retryable(true,false),"transient cause keeps its classification");
  check(!UnderlayAttempt.retryable(false,false),"auth or config failure on a stable network stays terminal");

  attempt.clear();
  check(attempt.network()==null&&!attempt.changed(null),"cleared after teardown");
 }
}
