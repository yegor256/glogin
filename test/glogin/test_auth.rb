# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2017-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../../lib/glogin/cookie'
require_relative '../test__helper'

class TestAuth < Minitest::Test
  def test_authenticate_via_https
    stub_request(:post, 'https://github.com/login/oauth/access_token').to_return(
      body: { access_token: 'some-token' }.to_json
    )
    stub_request(:get, 'https://api.github.com/user').to_return(
      body: { auth_code: '437849732894732', login: 'yegor256' }.to_json
    )
    assert_equal('yegor256', GLogin::Auth.new('1234', '4433', 'https://example.org').user('437849732894732')['login'])
  end

  def test_login_uri
    assert(
      GLogin::Auth.new(
        'client_id', 'client_secret',
        'http://www.example.com/github-oauth'
      ).login_uri.start_with?('https://github.com/login/oauth/authorize')
    )
  end

  def test_get_fake_user
    assert_equal('torvalds', GLogin::Auth.new('99999', '', 'http://www.example.com/github-oauth').user('1234567890')['login'])
  end

  def test_failed_authentication
    auth = GLogin::Auth.new('1234', '4433', 'https://example.org')
    stub_request(:post, 'https://github.com/login/oauth/access_token').to_return(status: 401)
    assert_includes(
      assert_raises(StandardError) { auth.user('437849732894732') }.message,
      'with code "4378***********"'
    )
  end

  def test_escapes_various_lengths
    auth = GLogin::Auth.new('1234', '4433', 'https://example.org')
    cases = {
      '' => '""',
      'a' => '"a"',
      'abc' => '"abc"',
      'abcd' => '"abcd"',
      'abcdefgh' => '"abcd****"',
      'abcdefghij' => '"abcd******"'
    }
    cases.each do |input, expected|
      assert_equal(expected, auth.__send__(:escape, input))
    end
  end

  def test_short_code_http_error
    auth = GLogin::Auth.new('1234', '4433', 'https://example.org')
    stub_request(:post, 'https://github.com/login/oauth/access_token').to_return(status: 401)
    assert_includes(assert_raises(StandardError) { auth.user('abc') }.message, 'HTTP error #401 with code "abc":')
  end

  def test_short_code_network_error
    auth = GLogin::Auth.new('1234', '4433', 'https://example.org')
    stub_request(:post, 'https://github.com/login/oauth/access_token')
      .to_raise(Net::OpenTimeout.new('execution expired'))
    assert_includes(
      assert_raises(GLogin::ConnectionError) { auth.user('abc') }.message,
      'token exchange with code "abc"'
    )
  end

  def test_short_token_network_error
    auth = GLogin::Auth.new('1234', '4433', 'https://example.org')
    stub_request(:post, 'https://github.com/login/oauth/access_token').to_return(
      body: { access_token: 'abc' }.to_json
    )
    stub_request(:get, 'https://api.github.com/user').to_raise(Errno::ECONNREFUSED.new('connection refused'))
    assert_includes(
      assert_raises(GLogin::ConnectionError) { auth.user('abc') }.message,
      'user fetch with token "abc"'
    )
  end

  def test_short_token_http_error
    auth = GLogin::Auth.new('1234', '4433', 'https://example.org')
    stub_request(:post, 'https://github.com/login/oauth/access_token').to_return(
      body: { access_token: 'abc' }.to_json
    )
    stub_request(:get, 'https://api.github.com/user').to_return(status: 401, body: 'Unauthorized')
    assert_includes(
      assert_raises(StandardError) { auth.user('abc') }.message,
      'HTTP error #401 with token "abc": Unauthorized'
    )
  end

  def test_broken_json
    auth = GLogin::Auth.new('1234', '4433', 'https://example.org')
    stub_request(:post, 'https://github.com/login/oauth/access_token').to_return(body: 'Hello!')
    e = assert_raises(StandardError) { auth.user('47839893') }
    assert_includes(e.message, 'unexpected', e)
  end

  def test_no_token_in_json
    auth = GLogin::Auth.new('1234', '4433', 'https://example.org')
    stub_request(:post, 'https://github.com/login/oauth/access_token').to_return(body: '{}')
    e = assert_raises(StandardError) { auth.user('47839893') }
    assert_includes(e.message, 'There is no \'access_token\'', e)
  end

  def test_wraps_dns_failure_on_token_exchange
    require('socket')
    auth = GLogin::Auth.new('1234', '4433', 'https://example.org')
    stub_request(:post, 'https://github.com/login/oauth/access_token')
      .to_raise(Socket::ResolutionError.new('getaddrinfo: Name or service not known'))
    e = assert_raises(GLogin::ConnectionError) { auth.user('437849732894732') }
    assert_kind_of(GLogin::Error, e)
    assert_kind_of(Socket::ResolutionError, e.cause)
  end

  def test_wraps_connection_refused_on_user_fetch
    auth = GLogin::Auth.new('1234', '4433', 'https://example.org')
    stub_request(:post, 'https://github.com/login/oauth/access_token').to_return(
      body: { access_token: 'some-token' }.to_json
    )
    stub_request(:get, 'https://api.github.com/user').to_raise(Errno::ECONNREFUSED.new('connection refused'))
    assert_kind_of(Errno::ECONNREFUSED, assert_raises(GLogin::ConnectionError) { auth.user('437849732894732') }.cause)
  end

  def test_wraps_timeout_on_token_exchange
    auth = GLogin::Auth.new('1234', '4433', 'https://example.org')
    stub_request(:post, 'https://github.com/login/oauth/access_token')
      .to_raise(Net::OpenTimeout.new('execution expired'))
    assert_raises(GLogin::ConnectionError) { auth.user('437849732894732') }
  end

  def test_does_not_disable_ssl_verification
    auth = GLogin::Auth.new('1234', '4433', 'https://example.org')
    stub_request(:post, 'https://github.com/login/oauth/access_token')
      .to_return(body: { access_token: 'some-token' }.to_json)
    stub_request(:get, 'https://api.github.com/user').to_return(body: { login: 'yegor256' }.to_json)
    clients = HttpSpy.record { auth.user('437849732894732') }
    refute_empty(clients, 'expected Net::HTTP instances to be created')
    clients.each do |http|
      assert_predicate(http, :use_ssl?, "HTTPS should be on for #{http.address}")
      refute_equal(
        OpenSSL::SSL::VERIFY_NONE, http.verify_mode,
        "SSL verification must not be disabled for #{http.address} (issue #170)"
      )
    end
  end
end
