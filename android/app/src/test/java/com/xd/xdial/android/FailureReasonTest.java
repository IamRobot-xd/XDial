package com.xd.xdial.android;

import static org.junit.Assert.assertEquals;
import org.junit.Test;

public class FailureReasonTest {
 @Test public void namesTheRuleAndTheHost(){
  String detail="rule set \"国内网站\" is unavailable and has no valid local copy: protected resource fetch failed: Get \"https://rules.example.com\": remote host could not be resolved";
  assertEquals("规则下载失败",FailureReason.headline(detail));
  assertEquals("规则「国内网站」：无法解析 rules.example.com 的地址",FailureReason.describe(detail,false));
 }
 @Test public void reportsHttpStatus(){
  assertEquals("rules.example.com 返回 HTTP 404",FailureReason.describe("Get \"https://rules.example.com\": HTTP 404",false));
 }
 @Test public void keepsUnknownCauses(){
  assertEquals("",FailureReason.headline("something new happened"));
  assertEquals("something new happened",FailureReason.describe("something new happened",false));
  assertEquals("",FailureReason.describe("",true));
 }
}
