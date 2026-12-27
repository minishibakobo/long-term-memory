require "fileutils"
require "openssl"
require "socket"
require "tmpdir"

# huggingface.co の代役。HTTPS proxy として CONNECT を受け、その場で TLS を終端する。
# file は本物と同じく、別の host への redirect の先で返す。
class FakeHub
  HOST = "huggingface.co".freeze
  STORE = "store.example".freeze

  attr_reader :requests

  # files は「URL の path => 中身」。中身が nil なら途中で切る。
  def initialize(files)
    @files = files
    @requests = []
    @key = OpenSSL::PKey::EC.generate("prime256v1")
    @certificate = certificate
    @directory = Dir.mktmpdir("fake-hub")
    File.write(File.join(@directory, "ca.pem"), @certificate.to_pem)
    @listener = TCPServer.new("127.0.0.1", 0)
    @thread = Thread.new { serve }
  end

  def environment
    proxy = "http://127.0.0.1:#{@listener.addr[1]}"
    { "https_proxy" => proxy, "HTTPS_PROXY" => proxy, "no_proxy" => nil, "NO_PROXY" => nil, "CURL_CA_BUNDLE" => File.join(@directory, "ca.pem"), "SSL_CERT_FILE" => nil }
  end

  def close
    @thread.kill
    @listener.close
    FileUtils.remove_entry(@directory)
  end

  private

  def certificate
    OpenSSL::X509::Certificate.new.tap do |cert|
      cert.version = 2
      cert.serial = 1
      cert.subject = cert.issuer = OpenSSL::X509::Name.parse("/CN=fake hub")
      cert.public_key = @key
      cert.not_before = Time.now - 3600
      cert.not_after = Time.now + 86_400
      extensions = OpenSSL::X509::ExtensionFactory.new(cert, cert)
      cert.add_extension(extensions.create_extension("basicConstraints", "CA:TRUE", true))
      cert.add_extension(extensions.create_extension("subjectAltName", "DNS:#{HOST},DNS:#{STORE}"))
      cert.sign(@key, "SHA256")
    end
  end

  def serve
    context = OpenSSL::SSL::SSLContext.new
    context.cert = @certificate
    context.key = @key
    loop do
      client = @listener.accept
      accept(client, context)
    rescue OpenSSL::SSL::SSLError, SystemCallError, IOError
      nil
    ensure
      client&.close
    end
  end

  def accept(client, context)
    host = client.gets.to_s.split[1].to_s.delete_suffix(":443")
    nil until client.gets.to_s.chomp.empty?
    client.write("HTTP/1.1 200 Connection established\r\n\r\n")
    tls = OpenSSL::SSL::SSLSocket.new(client, context)
    tls.accept
    path = tls.gets.to_s.split[1]
    nil until tls.gets.to_s.chomp.empty?
    @requests << "#{host}#{path}"
    answer(tls, host, path)
    tls.close
  end

  def answer(tls, host, path)
    if !@files.key?(path)
      tls.write("HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n")
    elsif host == HOST
      tls.write("HTTP/1.1 302 Found\r\nLocation: https://#{STORE}#{path}\r\nContent-Length: 0\r\nConnection: close\r\n\r\n")
    else
      body = @files[path]
      tls.write("HTTP/1.1 200 OK\r\nContent-Length: #{body ? body.bytesize : 1_000}\r\nConnection: close\r\n\r\n", body || "half")
    end
  end
end
