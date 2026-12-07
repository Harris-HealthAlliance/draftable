# frozen_string_literal: true
require 'openssl'
require 'json'
require 'time'

module Draftable
  class Api
    # The API paginates with limit/offset, so the listing methods walk the pages
    # rather than trusting a single response to hold every comparison.
    PAGE_LIMIT = 100

    attr_reader :api_key, :api_url, :account

    def initialize
      @api_key = Draftable.configuration.api_key
      @api_url = Draftable.configuration.api_url
      @account = Draftable.configuration.account
    end

    def create(old_file:, new_file:, token: nil, left_title: nil, right_title: nil, expires: nil)
      post('/comparisons', build_post_request_body(old_file, new_file, token, left_title, right_title, expires))['identifier']
    end

    # yields each comparison on the account as a hash, one page at a time, so a
    # caller that only needs to look at each one never holds the whole account.
    # Prefer this to #all on a large account.
    #
    # Termination is driven by a short page rather than the reported count, so a
    # response that omits count does not silently truncate the walk.
    #
    # Paging is by offset, so deleting as the walk proceeds will skip comparisons:
    # each deletion moves the remainder down a place and the walk steps over them,
    # returning normally having seen only part of the account. Collect what is to be
    # removed and delete once the walk has finished.
    def each_comparison
      return to_enum(:each_comparison) unless block_given?

      offset = 0
      done = false

      # Deliberately not Kernel#loop: it rescues StopIteration, so one raised inside
      # the caller's block would end the walk as though it had finished normally,
      # having silently covered only part of the account.
      until done
        results = get('/comparisons', {limit: PAGE_LIMIT, offset: offset})['results'] || []
        results.each { |comparison| yield comparison }
        offset += results.size
        done = results.size < PAGE_LIMIT
      end
    end

    # returns every comparison on the account as an array of hashes. Peak memory is
    # proportional to the size of the account, so #each_comparison is the better
    # choice unless the whole set is genuinely needed at once.
    def all
      each_comparison.to_a
    end

    def delete(token)
      destroy("/comparisons/#{token}")
    end

    # returns a URL to a public comparison as a string
    def comparison(token)
      "#{@api_url}/comparisons/viewer/#{account}/#{token}"
    end

    # returns a URL to a private comparison as a string
    def private_comparison(token, valid_until)
      uri = URI.parse("#{@api_url}/comparisons/viewer/#{account}/#{token}")
      uri.query = "valid_until=#{valid_until}&signature=#{viewer_url_signature(token, valid_until)}"
      uri.to_s
    end

    # :ready, :failed, :pending, or :not_found when the comparison does not exist.
    #
    # A comparison past its expiry time is :not_found too. Draftable removes expired
    # comparisons on a schedule, and until it does the API still returns one while the
    # viewer refuses to show it, so its ready state says nothing about whether it can
    # be viewed.
    def status(token)
      response = begin
        get('/comparisons/' + token)
      rescue NotFound
        return :not_found
      end

      return :not_found if expired?(response['expiry_time'])

      is_ready = response['ready']
      has_failed = response['failed']
      if is_ready and has_failed
        :failed
      elsif is_ready and !has_failed
        :ready
      else
        :pending
      end
    end

    private

    def get(path, params = {})
      url = "#{@api_url}#{path}"
      response = Faraday.new(url).get do |req|
        req.params = params
        req.headers = set_headers({})
      end

      if response.status == 200
        JSON.parse(response.body)
      else
      raise_for(:GET, url, response)
      end
    end

    def post(path, body)
      url = @api_url + path
      request = Faraday.new(url) do |f|
        f.request :multipart
        f.request :url_encoded
        f.adapter :net_http
      end

      response = request.post(url, post_payload(body), set_headers(body))

      if response.status == 201
        JSON.parse(response.body)
      else
      raise_for(:POST, url, response)
      end
    end

    def destroy(path)
      url = "#{@api_url}#{path}"
      response = Faraday.new(url).delete do |req|
        req.headers = set_headers({})
      end

      return true if [200, 204].include?(response.status)
      # Draftable expires comparisons on its own schedule, so one that has already
      # gone is a success rather than an error. Keeps a bulk cleanup idempotent.
      return true if response.status == 404

      raise_for(:DELETE, url, response)
    end

    # The signing policy is a JSON object whose key order is significant, serialised
    # without whitespace, then HMAC-SHA256'd with the API key and hex encoded.
    def viewer_url_signature(token, valid_until)
      policy = {account_id: account.to_s, identifier: token.to_s, valid_until: valid_until.to_i}

      OpenSSL::HMAC.hexdigest('SHA256', api_key, policy.to_json)
    end

    def raise_for(verb, url, response)
      message = "#{verb} request to #{url} failed with status #{response.status}. Response body: #{response.body}"

      raise NotFound, message if response.status == 404

      raise Error, message
    end

    def build_post_request_body(old_file, new_file, token, left_title, right_title, expires = nil)
      post_body = default_post_body
      post_body[:left] = add_side_file(old_file)
      post_body[:right] = add_side_file(new_file)
      post_body[:left][:display_name] = display_name_for(left_title)
      post_body[:right][:display_name] = display_name_for(right_title)
      post_body[:token] = token if token
      post_body[:expiry_time] = expiry_time_for(expires) unless expires.nil?
      post_body
    end

    # Always a stripped string, so display_name is predictable on the wire whatever
    # the caller passes. A blank or nil title becomes an empty string.
    def display_name_for(title)
      title.to_s.strip
    end

    # Draftable deletes a comparison and its stored artefacts at expiry_time, and
    # rejects anything that is not an absolute UTC timestamp in the future. A
    # duration in seconds is resolved against now for convenience.
    def expiry_time_for(expires)
      time = case expires
             when Numeric then Time.now.utc + expires
             when Time then expires.getutc
             else expires.respond_to?(:to_time) ? expires.to_time&.getutc : nil
             end

      raise ArgumentError, 'expires must be a Time or a duration in seconds' unless time.is_a?(Time)
      raise ArgumentError, 'expires must be in the future' unless time > Time.now.utc

      time.iso8601
    end

    # A missing or unreadable expiry is treated as no expiry, so the comparison is
    # reported by its state as before rather than discarded on a guess.
    def expired?(expiry_time)
      return false unless expiry_time.is_a?(String) && !expiry_time.strip.empty?

      Time.iso8601(expiry_time) <= Time.now
    rescue ArgumentError
      false
    end

    # currently we only support PDF documents
    def default_post_body
      {
        left: {},
        right: {},
        public: false
      }
    end

    def add_side_file(file)
      side = {}
      side[:file_type] = 'pdf'
      if file.is_a?(IO)
        side[:file] = Faraday::Multipart::FilePart.new(file, 'application/pdf', File.basename(file.path))
        side[:display_name] = File.basename(file.path)
      elsif file.is_a? URI
        side[:source_url] = file.to_s
      else
        raise ArgumentError.new("The comparison file has to be an instance of IO or URI")
      end
      side
    end

    def set_headers(body)
      headers = {:Authorization => "Token #{api_key}"}
      # A multipart Content-Type is deliberately not set here. Faraday's multipart
      # middleware sets it along with the boundary, and forcing it without one
      # produces a request no server can parse.
      headers["Content-Type"] = "application/json" unless multipart?(body)
      headers
    end

    def multipart?(body)
      !(body.dig(:right, :file) || body.dig(:left, :file)).nil?
    end

    # An upload has to stay a Hash for the multipart middleware to build a real
    # multipart body from it. Only the JSON form is serialised here.
    def post_payload(body)
      multipart?(body) ? flatten_for_upload(body) : body.to_json
    end

    # Draftable takes upload fields flat and dot delimited rather than nested the
    # way the JSON form expects.
    def flatten_for_upload(body)
      body.each_with_object({}) do |(key, value), flat|
        if value.is_a?(Hash)
          value.each { |inner_key, inner_value| flat["#{key}.#{inner_key}"] = upload_value(inner_value) }
        else
          flat[key.to_s] = upload_value(value)
        end
      end
    end

    def upload_value(value)
      value.is_a?(Faraday::Multipart::FilePart) ? value : value.to_s
    end
  end
end
