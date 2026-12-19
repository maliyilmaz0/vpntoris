//go:build windows

package main

func nativeFortiSupported(c VPNConfig) bool { return c.Type == "openfortivpn" && nativeHelperReady() }
func nativeFortiNeedsOTP(name string) bool  { return nativeOpenConnectNeedsOTP(name) }
func nativeFortiConnect(c VPNConfig) error {
	c.Type = "openconnect"
	c.OpenConnectProtocol = "fortinet"
	return nativeOpenConnectConnect(c)
}
func nativeFortiTraffic(name string) (uint64, uint64, int64, error) {
	return nativeOpenVPNTraffic(name)
}
