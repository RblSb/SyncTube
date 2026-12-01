package test.tests;

import server.cache.YtdlpCache;
import utest.Assert;
import utest.Test;

class TestCache extends Test {
	function testYtdlpUrlValidation() {
		Assert.isNull(YtdlpCache.validateUrl("-test"));
		Assert.isNull(YtdlpCache.validateUrl("--flag=1"));
		Assert.isNull(YtdlpCache.validateUrl(""));

		final ftp = "ftp" + "://example.org/video.mp4";
		Assert.isNull(YtdlpCache.validateUrl(ftp));

		final local = "http" + "://localhost/video.mp4";
		final loopback = "http" + "://127.0.0.1:4200/";
		final lan = "http" + "://192.168.1.10/video.mp4";
		Assert.isNull(YtdlpCache.validateUrl(local));
		Assert.isNull(YtdlpCache.validateUrl(loopback));
		Assert.isNull(YtdlpCache.validateUrl(lan));

		final ok = "https" + "://example.org/video.mp4";
		Assert.equals(ok, YtdlpCache.validateUrl(ok));
	}
}
