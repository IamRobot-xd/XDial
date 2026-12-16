package com.xd.xdial.android;

/**
 * The Underlay snapshot one connection attempt was bound to. When that network
 * is lost or its LinkProperties change before the attempt fails, the failure
 * is a network fact rather than a verdict on the Line: Android destroys
 * sockets of a departed network and the dial may surface any error type.
 * Such failures stay under the bounded recovery budget instead of ending the
 * connection, matching the Windows service's underlay-changed rule.
 *
 * Generic so the decision is testable without Android framework classes.
 */
final class UnderlayAttempt<N,L> {
 private N network;
 private L links;

 void begin(N network,L links){this.network=network;this.links=links;}
 void clear(){network=null;links=null;}
 N network(){return network;}

 /** @param current the OS's present LinkProperties for {@link #network()}; null once it is lost. */
 boolean changed(L current){return network!=null&&(current==null||!current.equals(links));}

 static boolean retryable(boolean transientCause,boolean underlayChanged){return transientCause||underlayChanged;}
}
