# frozen_string_literal: true
#
require 'time'
require 'byebug'
require 'minitest/autorun'
require 'minitest/assertions'
require 'draftable'
require 'faraday'
require 'webmock/minitest'
require 'uri'


class ApiTest < Minitest::Test

  def setup
    Draftable.reset
    Draftable.configure do |config|
      config.api_key = 'xxx'
      config.account = 'zzz'
    end unless Draftable.configured?
    @api = Draftable::Api.new
  end

  # super matters: WebMock hooks its per-test stub and request-count reset into
  # teardown, so skipping it leaks requests between tests.
  def teardown
    File.unlink('old_file.pdf') if File.exist?('old_file.pdf')
    File.unlink('new_file.pdf') if File.exist?('new_file.pdf')
    super
  end

  def test_should_build_request_with_two_files
    old_file = File.open('old_file.pdf', 'wb+')
    new_file = File.open('new_file.pdf', 'wb+')
    assert Draftable.configuration.valid?
    stub_request(:post, 'https://api.draftable.com/comparisons')
      .with(headers: {'Authorization' => "Token xxx",
                      "Content-Type" => %r{\Amultipart/form-data; boundary=.+}})
      .to_return(status: 201,
                 body: {
                   identifier: "token-xx",
                   creation_time: Time.now.utc.iso8601(3),
                   expiry_time: nil,
                   public: false,
                   ready: true
                 }.to_json)
    api_response = @api.create(old_file: old_file, new_file: new_file, token: 'token-xx')
    assert_equal 'token-xx', api_response
  end

  # A JSON-serialised body cannot be turned into a multipart request, so this
  # asserts the real encoding on the wire rather than only the constructed body.
  def test_should_upload_files_as_a_real_multipart_body
    old_file = File.open('old_file.pdf', 'wb+')
    new_file = File.open('new_file.pdf', 'wb+')

    request = stub_request(:post, 'https://api.draftable.com/comparisons')
                .with { |req|
                  req.headers['Content-Type'] =~ %r{\Amultipart/form-data; boundary=.+} &&
                    req.body.include?('name="left.file_type"') &&
                    req.body.include?('name="left.file"') &&
                    req.body.include?('name="right.file"') &&
                    req.body.include?('name="public"') &&
                    !req.body.start_with?('{')
                }
                .to_return(status: 201, body: {identifier: 'token-xx'}.to_json)

    @api.create(old_file: old_file, new_file: new_file, token: 'token-xx')

    assert_requested request
  end

  def test_should_flatten_nested_sides_for_an_upload
    file = Faraday::Multipart::FilePart.new(File.open('old_file.pdf', 'wb+'), 'application/pdf')
    body = {left: {file_type: 'pdf', file: file}, right: {file_type: 'pdf'}, public: false}

    flat = @api.send(:flatten_for_upload, body)

    assert_equal 'pdf', flat['left.file_type']
    assert_same file, flat['left.file'], 'the file part must survive flattening unchanged'
    assert_equal 'false', flat['public']
    refute flat.key?(:left)
  end

  def test_should_not_force_a_content_type_for_an_upload
    file = Faraday::Multipart::FilePart.new(File.open('old_file.pdf', 'wb+'), 'application/pdf')
    headers = @api.send(:set_headers, {left: {file: file}, right: {}})

    refute headers.key?('Content-Type'),
           'Faraday must set the multipart Content-Type so it carries a boundary'
  end

  def test_should_send_json_content_type_when_there_is_no_upload
    headers = @api.send(:set_headers, {left: {source_url: 'https://example.com/a.pdf'}, right: {}})

    assert_equal 'application/json', headers['Content-Type']
  end

  def test_should_create_comparison_with_2_urls
    old_file = URI.parse('https://s3.probably.amazon.com/bucket/old_file.pdf')
    new_file = URI.parse('https://s3.probably.amazon.com/bucket/new_file.pdf')
    assert Draftable.configuration.valid?
    stub_request(:post, 'https://api.draftable.com/comparisons')
      .with(headers: {'Authorization' => "Token xxx",
                      "Content-Type" => "application/json"})
      .to_return(status: 201,
                 body: {
                   identifier: "token-xx",
                   creation_time: Time.now.utc.iso8601(3),
                   expiry_time: nil,
                   public: false,
                   ready: true
                 }.to_json)
    api_response = @api.create(old_file: old_file, new_file: new_file, token: 'token-xx')
    assert_equal 'token-xx', api_response
  end

  def test_should_check_status_of_a_comparison
    # pending
    stub_request(:get, 'https://api.draftable.com/comparisons/token-xx')
      .with(headers: {'Authorization' => "Token xxx",
                      "Content-Type" => "application/json"})
      .to_return(status: 200,
                 body: {identifier: "token-xx",
                        left: {
                          source_url: "https://www.testurl.com/old-example.pdf",
                          display_name: "old-example.pdf",
                          file_type: "pdf"
                        },
                        right: {
                          source_url: "https://www.testurl.com/newer-example.pdf",
                          display_name: "newer-example.pdf",
                          file_type: "pdf"
                        },
                        creation_time: Time.now.utc.iso8601(3),
                        expiry_time: '',
                        public: false,
                        ready: false
                 }.to_json)
    # ready
    stub_request(:get, 'https://api.draftable.com/comparisons/token-yy')
      .with(headers: {'Authorization' => "Token xxx",
                      "Content-Type" => "application/json"})
      .to_return(status: 200,
                 body: {identifier: "token-yy",
                        left: {
                          source_url: "https://www.testurl.com/old-example.pdf",
                          display_name: "old-example.pdf",
                          file_type: "pdf"
                        },
                        right: {
                          source_url: "https://www.testurl.com/newer-example.pdf",
                          display_name: "newer-example.pdf",
                          file_type: "pdf"
                        },
                        creation_time: Time.now.utc.iso8601(3),
                        expiry_time: '',
                        public: false,
                        ready: true,
                        failed: false
                 }.to_json)

    # failed
    stub_request(:get, 'https://api.draftable.com/comparisons/token-zz')
      .with(headers: {'Authorization' => "Token xxx",
                      "Content-Type" => "application/json"})
      .to_return(status: 200,
                 body: {identifier: "token-zz",
                        left: {
                          source_url: "https://www.testurl.com/old-example.pdf",
                          display_name: "old-example.pdf",
                          file_type: "pdf"
                        },
                        right: {
                          source_url: "https://www.testurl.com/newer-example.pdf",
                          display_name: "newer-example.pdf",
                          file_type: "pdf"
                        },
                        creation_time: Time.now.utc.iso8601(3),
                        expiry_time: '',
                        public: false,
                        ready: true,
                        failed: true
                 }.to_json)

    assert_equal :pending, @api.status('token-xx')
    assert_equal :ready, @api.status('token-yy')
    assert_equal :failed, @api.status('token-zz')
  end

  # An expired comparison is gone rather than broken, so callers get a status they
  # can branch on instead of having to inspect an exception message.
  def test_should_report_a_missing_comparison_as_not_found
    stub_request(:get, 'https://api.draftable.com/comparisons/gone')
      .to_return(status: 404, body: {detail: 'Not found.'}.to_json)

    assert_equal :not_found, @api.status('gone')
  end

  def test_should_report_a_comparison_past_its_expiry_time_as_not_found
    stub_comparison('expired', ready: true, failed: false, expiry_time: (Time.now.utc - 60).iso8601(3))

    assert_equal :not_found, @api.status('expired')
  end

  def test_should_report_an_expired_comparison_as_not_found_whatever_its_state
    stub_comparison('expired-pending', ready: false, expiry_time: (Time.now.utc - 60).iso8601(3))
    stub_comparison('expired-failed', ready: true, failed: true, expiry_time: (Time.now.utc - 60).iso8601(3))

    assert_equal :not_found, @api.status('expired-pending')
    assert_equal :not_found, @api.status('expired-failed')
  end

  def test_should_compare_expiry_times_given_in_another_zone_as_absolute_times
    stub_comparison('expired-offset', ready: true, failed: false,
                                      expiry_time: (Time.now - 60).getlocal('+05:00').iso8601)
    stub_comparison('live-offset', ready: true, failed: false,
                                   expiry_time: (Time.now + 3600).getlocal('-05:00').iso8601)

    assert_equal :not_found, @api.status('expired-offset')
    assert_equal :ready, @api.status('live-offset')
  end

  def test_should_report_a_comparison_with_a_future_expiry_time_by_its_state
    stub_comparison('live', ready: true, failed: false, expiry_time: (Time.now.utc + 3600).iso8601(3))

    assert_equal :ready, @api.status('live')
  end

  def test_should_report_a_comparison_without_a_usable_expiry_time_by_its_state
    stub_comparison('absent-expiry', ready: true, failed: false)
    stub_comparison('no-expiry', ready: true, failed: false, expiry_time: nil)
    stub_comparison('blank-expiry', ready: true, failed: false, expiry_time: '')
    stub_comparison('garbled-expiry', ready: true, failed: false, expiry_time: 'not a time')

    assert_equal :ready, @api.status('absent-expiry')
    assert_equal :ready, @api.status('no-expiry')
    assert_equal :ready, @api.status('blank-expiry')
    assert_equal :ready, @api.status('garbled-expiry')
  end

  def test_should_raise_a_typed_not_found_for_other_requests
    stub_request(:post, 'https://api.draftable.com/comparisons')
      .to_return(status: 404, body: {detail: 'Not found.'}.to_json)

    assert_raises(Draftable::NotFound) do
      @api.create(old_file: url_side, new_file: url_side)
    end
  end

  def test_not_found_should_be_rescuable_as_a_draftable_error
    assert Draftable::NotFound.ancestors.include?(Draftable::Error)
    assert Draftable::Error.ancestors.include?(StandardError)
  end

  def test_should_raise_a_draftable_error_for_a_server_failure
    stub_request(:get, 'https://api.draftable.com/comparisons/boom')
      .to_return(status: 500, body: 'kaboom')

    error = assert_raises(Draftable::Error) { @api.status('boom') }
    refute_instance_of Draftable::NotFound, error
    assert_match(/failed with status 500/, error.message)
  end

  def test_module_should_report_not_found_status
    stub_request(:get, 'https://api.draftable.com/comparisons/gone')
      .to_return(status: 404, body: {detail: 'Not found.'}.to_json)

    assert_equal :not_found, Draftable.status('gone')
  end

  def test_should_display_public_comparison
    assert_equal 'https://api.draftable.com/comparisons/viewer/zzz/token-yy', @api.comparison('token-yy')
  end

  # Golden signature for fixed inputs, so a change to the signing payload shape
  # fails here rather than silently producing URLs the API rejects. The expected
  # value is cross-checked against Draftable's documented scheme: an HMAC-SHA256 of
  # {"account_id":"zzz","identifier":"token-yy","valid_until":1900000000} keyed on
  # the API key.
  def test_should_display_private_comparison
    expected = 'https://api.draftable.com/comparisons/viewer/zzz/token-yy' \
               '?valid_until=1900000000' \
               '&signature=c826c4ab028f24c6324a9e5957511b3017f8410ab1b2c078e6225147aa8ae1f1'

    assert_equal expected, @api.private_comparison('token-yy', 1900000000)
  end

  def test_should_sign_the_viewer_url_over_an_ordered_json_policy
    policy = {account_id: 'zzz', identifier: 'token-yy', valid_until: 1900000000}.to_json
    expected = OpenSSL::HMAC.hexdigest('SHA256', 'xxx', policy)

    assert_equal expected, @api.send(:viewer_url_signature, 'token-yy', 1900000000)
  end

  def test_should_coerce_the_viewer_url_valid_until_to_an_integer
    assert_equal @api.send(:viewer_url_signature, 'token-yy', 1900000000),
                 @api.send(:viewer_url_signature, 'token-yy', '1900000000')
  end

  def test_should_build_post_body_for_url_source
    old_file = 'https://very.secure.file_hosting.com/old_file.pdf'
    new_file = 'https://very.secure.file_hosting.com/new_file.pdf'
    expected_output = {
      left: {file_type: 'pdf',
             source_url: old_file,
             display_name: 'Old Version'},
      right: {file_type: 'pdf',
              source_url: new_file,
              display_name: 'New Version'},
      public: false
    }
    output = @api.send(:build_post_request_body, URI.parse(old_file), URI.parse(new_file), nil,
                       'Old Version', 'New Version')
    assert_equal expected_output, output
  end

  def test_should_build_post_body_for_upload_source
    old_file = File.open('old_file.pdf', 'wb+')
    new_file = File.open('new_file.pdf', 'wb+')
    output = @api.send(:build_post_request_body, old_file, new_file, nil, 'Old Version', 'New Version')
    assert !output[:public]
    assert_equal 'pdf', output[:left][:file_type]
    assert_equal 'Old Version', output[:left][:display_name]
    assert_equal 'pdf', output[:right][:file_type]
    assert_equal 'New Version', output[:right][:display_name]
    assert_instance_of Faraday::Multipart::FilePart, output[:left][:file]
    assert_instance_of Faraday::Multipart::FilePart, output[:right][:file]
  end

  # An explicit title takes precedence over the uploaded file's own name.
  def test_should_fall_back_to_a_blank_display_name_for_an_untitled_upload
    old_file = File.open('old_file.pdf', 'wb+')
    new_file = File.open('new_file.pdf', 'wb+')
    output = @api.send(:build_post_request_body, old_file, new_file, nil, nil, nil)
    assert_equal '', output[:left][:display_name]
    assert_equal '', output[:right][:display_name]
  end

  def test_should_blank_a_whitespace_only_display_name
    old_file = URI.parse('https://very.secure.file_hosting.com/old_file.pdf')
    new_file = URI.parse('https://very.secure.file_hosting.com/new_file.pdf')
    output = @api.send(:build_post_request_body, old_file, new_file, nil, "  \t ", nil)
    assert_equal '', output[:left][:display_name]
    assert_equal '', output[:right][:display_name]
  end

  def test_should_strip_surrounding_whitespace_from_a_display_name
    output = @api.send(:build_post_request_body, url_side, url_side, nil, "  Version 2\n", nil)

    assert_equal 'Version 2', output[:left][:display_name]
  end

  def test_should_always_send_a_string_display_name
    output = @api.send(:build_post_request_body, url_side, url_side, nil, :draft, nil)

    assert_instance_of String, output[:left][:display_name]
    assert_equal 'draft', output[:left][:display_name]
  end

  def test_should_omit_expiry_time_when_expires_is_not_given
    old_file = URI.parse('https://very.secure.file_hosting.com/old_file.pdf')
    new_file = URI.parse('https://very.secure.file_hosting.com/new_file.pdf')
    output = @api.send(:build_post_request_body, old_file, new_file, nil, nil, nil)
    refute output.key?(:expiry_time), 'expiry_time must be absent so the comparison never expires'
  end

  def test_should_send_expiry_time_as_utc_iso8601_for_a_duration
    ninety_days = 90 * 24 * 60 * 60

    output = @api.send(:build_post_request_body, url_side, url_side, nil, nil, nil, ninety_days)

    assert_match(/\A\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z\z/, output[:expiry_time],
                 'Draftable rejects an expiry that is not an absolute UTC timestamp')
    assert_in_delta (Time.now.utc + ninety_days).to_f, Time.iso8601(output[:expiry_time]).to_f, 5
  end

  # A non-UTC input pins the conversion itself, which an already-UTC input cannot.
  def test_should_convert_a_non_utc_expiry_to_utc
    expires_at = Time.new(2030, 1, 1, 12, 0, 0, '+05:30')

    output = @api.send(:build_post_request_body, url_side, url_side, nil, nil, nil, expires_at)

    assert_equal '2030-01-01T06:30:00Z', output[:expiry_time]
  end

  def test_should_not_mutate_the_expiry_passed_in
    expires_at = Time.new(2030, 1, 1, 12, 0, 0, '+05:30')

    @api.send(:build_post_request_body, url_side, url_side, nil, nil, nil, expires_at)

    assert_equal '+05:30', expires_at.strftime('%:z')
  end

  def test_should_reject_an_expiry_in_the_past
    error = assert_raises(ArgumentError) do
      @api.send(:build_post_request_body, url_side, url_side, nil, nil, nil, Time.now.utc - 60)
    end
    assert_match(/must be in the future/, error.message)
  end

  def test_should_reject_a_negative_duration
    error = assert_raises(ArgumentError) do
      @api.send(:build_post_request_body, url_side, url_side, nil, nil, nil, -60)
    end
    assert_match(/must be in the future/, error.message)
  end

  def test_should_reject_an_expiry_that_is_neither_a_time_nor_a_duration
    error = assert_raises(ArgumentError) do
      @api.send(:build_post_request_body, url_side, url_side, nil, nil, nil, 'next tuesday')
    end
    assert_match(/must be a Time or a duration/, error.message)
  end

  def test_should_post_expiry_time_to_the_api
    request = stub_request(:post, 'https://api.draftable.com/comparisons')
                .with(body: hash_including('expiry_time' => /\A\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z\z/))
                .to_return(status: 201, body: {identifier: 'token-xx'}.to_json)

    @api.create(old_file: url_side, new_file: url_side, expires: 90 * 24 * 60 * 60)

    assert_requested request
  end

  def test_should_not_post_expiry_time_when_no_expiry_is_given
    request = stub_request(:post, 'https://api.draftable.com/comparisons')
                .with { |req| !JSON.parse(req.body).key?('expiry_time') }
                .to_return(status: 201, body: {identifier: 'token-xx'}.to_json)

    @api.create(old_file: url_side, new_file: url_side)

    assert_requested request
  end

  def test_should_list_all_comparisons_across_pages
    limit = Draftable::Api::PAGE_LIMIT
    full_page = (1..limit).map { |n| {identifier: "id-#{n}"} }

    stub_comparisons_page(offset: 0, results: full_page, count: limit + 1, once: true)
    stub_comparisons_page(offset: limit, results: [{identifier: 'last'}], count: limit + 1, once: true)

    identifiers = @api.all.map { |comparison| comparison['identifier'] }

    assert_equal limit + 1, identifiers.size
    assert_equal 'id-1', identifiers.first
    assert_equal 'last', identifiers.last
  end

  # A response that omits count must not truncate the walk, or a bulk cleanup
  # would silently ignore everything past the first page.
  def test_should_keep_paging_when_the_response_omits_count
    limit = Draftable::Api::PAGE_LIMIT
    full_page = (1..limit).map { |n| {identifier: "id-#{n}"} }

    stub_request(:get, 'https://api.draftable.com/comparisons')
      .with(query: {limit: limit, offset: 0})
      .to_return(status: 200, body: {results: full_page}.to_json).times(1)
      .then.to_timeout
    stub_request(:get, 'https://api.draftable.com/comparisons')
      .with(query: {limit: limit, offset: limit})
      .to_return(status: 200, body: {results: [{identifier: 'last'}]}.to_json).times(1)
      .then.to_timeout

    assert_equal limit + 1, @api.all.size
  end

  def test_should_stop_listing_when_a_page_comes_back_empty
    # A second request means the short-page guard has gone, so make it fatal
    # rather than let the suite loop.
    page = stub_request(:get, 'https://api.draftable.com/comparisons')
             .with(query: {limit: Draftable::Api::PAGE_LIMIT, offset: 0})
             .to_return(status: 200, body: {count: 99, offset: 0, results: []}.to_json).times(1)
             .then.to_timeout

    assert_equal [], @api.all
    assert_requested page, times: 1
  end

  def test_should_yield_every_comparison_across_pages
    limit = Draftable::Api::PAGE_LIMIT
    full_page = (1..limit).map { |n| {identifier: "id-#{n}"} }

    stub_comparisons_page(offset: 0, results: full_page, count: limit + 1, once: true)
    stub_comparisons_page(offset: limit, results: [{identifier: 'last'}], count: limit + 1, once: true)

    identifiers = []
    @api.each_comparison { |comparison| identifiers << comparison['identifier'] }

    assert_equal limit + 1, identifiers.size
    assert_equal 'id-1', identifiers.first
    assert_equal 'last', identifiers.last
  end

  # The point of the iterator is that a caller never holds the account in memory at
  # once, so a page must not be fetched before the previous one has been consumed.
  # Implementing each_comparison as all.each would satisfy the other examples here
  # but not this one.
  def test_should_not_fetch_the_next_page_before_the_enumerator_is_advanced
    limit = Draftable::Api::PAGE_LIMIT
    full_page = (1..limit).map { |n| {identifier: "id-#{n}"} }

    first_page = stub_comparisons_page(offset: 0, results: full_page, count: limit + 1, once: true)
    second_page = stub_comparisons_page(offset: limit, results: [{identifier: 'last'}], count: limit + 1, once: true)

    @api.each_comparison.first(1)

    assert_requested first_page, times: 1
    assert_not_requested second_page
  end

  # The block form is the one a bulk housekeeping caller uses, and laziness on the
  # enumerator path alone would leave it eager: a split implementation that returns a
  # lazy enumerator without a block and falls back to all.each with one passes every
  # other example here.
  def test_should_not_fetch_the_next_page_before_yielding_to_a_block
    limit = Draftable::Api::PAGE_LIMIT
    full_page = (1..limit).map { |n| {identifier: "id-#{n}"} }

    stub_comparisons_page(offset: 0, results: full_page, count: limit + 1, once: true)
    second_page = stub_comparisons_page(offset: limit, results: [{identifier: 'last'}], count: limit + 1, once: true)

    yielded = false
    @api.each_comparison do |_comparison|
      yielded = true
      assert_not_requested second_page
      break
    end

    assert yielded, 'expected the iterator to yield at least one comparison'
  end

  # Kernel#loop rescues StopIteration, so paging with it would treat one raised
  # inside the caller's block as the end of the walk and return normally, having
  # silently processed part of the account.
  def test_should_not_swallow_stop_iteration_raised_by_the_block
    limit = Draftable::Api::PAGE_LIMIT
    full_page = (1..limit).map { |n| {identifier: "id-#{n}"} }

    stub_comparisons_page(offset: 0, results: full_page, count: limit + 1, once: true)
    stub_comparisons_page(offset: limit, results: [{identifier: 'last'}], count: limit + 1, once: true)

    assert_raises(StopIteration) do
      @api.each_comparison { raise StopIteration }
    end
  end

  def test_should_keep_paging_the_iterator_when_the_response_omits_count
    limit = Draftable::Api::PAGE_LIMIT
    full_page = (1..limit).map { |n| {identifier: "id-#{n}"} }

    stub_request(:get, 'https://api.draftable.com/comparisons')
      .with(query: {limit: limit, offset: 0})
      .to_return(status: 200, body: {results: full_page}.to_json).times(1)
      .then.to_timeout
    stub_request(:get, 'https://api.draftable.com/comparisons')
      .with(query: {limit: limit, offset: limit})
      .to_return(status: 200, body: {results: [{identifier: 'last'}]}.to_json).times(1)
      .then.to_timeout

    assert_equal limit + 1, @api.each_comparison.to_a.size
  end

  def test_should_stop_the_iterator_when_a_page_comes_back_empty
    # A second request means the short-page guard has gone, so make it fatal
    # rather than let the suite loop.
    page = stub_request(:get, 'https://api.draftable.com/comparisons')
             .with(query: {limit: Draftable::Api::PAGE_LIMIT, offset: 0})
             .to_return(status: 200, body: {count: 99, offset: 0, results: []}.to_json).times(1)
             .then.to_timeout

    assert_equal [], @api.each_comparison.to_a
    assert_requested page, times: 1
  end

  # A body with no results key at all must terminate the walk rather than raise, or
  # dropping the nil guard would surface as a NoMethodError against a live account.
  def test_should_stop_the_iterator_when_a_page_omits_results
    page = stub_request(:get, 'https://api.draftable.com/comparisons')
             .with(query: {limit: Draftable::Api::PAGE_LIMIT, offset: 0})
             .to_return(status: 200, body: {count: 0}.to_json).times(1)
             .then.to_timeout

    assert_equal [], @api.each_comparison.to_a
    assert_requested page, times: 1
  end

  # No HTTP until the enumerator is advanced, so returning all.each — which fetches
  # a page at construction — does not satisfy this.
  def test_should_return_an_enumerator_without_a_block
    page = stub_comparisons_page(offset: 0, results: [{identifier: 'only'}], count: 1, once: true)

    enumerator = @api.each_comparison

    assert_kind_of Enumerator, enumerator
    assert_not_requested page
  end

  def test_module_should_expose_each_comparison
    stub_comparisons_page(offset: 0, results: [{identifier: 'only'}], count: 1, once: true)

    identifiers = []
    Draftable.each_comparison { |comparison| identifiers << comparison['identifier'] }

    assert_equal ['only'], identifiers
  end

  def test_module_each_comparison_should_return_an_enumerator_without_a_block
    stub_comparisons_page(offset: 0, results: [{identifier: 'only'}], count: 1, once: true)

    assert_kind_of Enumerator, Draftable.each_comparison
  end

  def test_should_delete_a_comparison
    request = stub_request(:delete, 'https://api.draftable.com/comparisons/token-yy')
                .with(headers: {'Authorization' => 'Token xxx'})
                .to_return(status: 204, body: '')

    assert_equal true, @api.delete('token-yy')
    assert_requested request
  end

  def test_should_treat_an_already_deleted_comparison_as_deleted
    stub_request(:delete, 'https://api.draftable.com/comparisons/gone')
      .to_return(status: 404, body: {detail: 'Not found.'}.to_json)

    assert_equal true, @api.delete('gone'),
                 'Draftable expires comparisons itself, so a bulk cleanup must tolerate one already gone'
  end

  def test_should_raise_when_deleting_a_comparison_fails
    stub_request(:delete, 'https://api.draftable.com/comparisons/token-zz')
      .to_return(status: 500, body: 'boom')

    error = assert_raises(StandardError) { @api.delete('token-zz') }
    assert_match(/failed with status 500/, error.message)
    assert_match(/boom/, error.message)
  end

  def test_module_should_forward_expires_to_the_api
    request = stub_request(:post, 'https://api.draftable.com/comparisons')
                .with(body: hash_including('expiry_time' => /\A\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z\z/))
                .to_return(status: 201, body: {identifier: 'token-xx'}.to_json)

    assert_equal 'token-xx', Draftable.compare(old_file: url_side, new_file: url_side, expires: 3600)
    assert_requested request
  end

  def test_module_should_expose_all
    stub_comparisons_page(offset: 0, results: [{identifier: 'a'}], count: 1)

    assert_equal %w[a], Draftable.all.map { |comparison| comparison['identifier'] }
  end

  def test_module_should_expose_delete
    request = stub_request(:delete, 'https://api.draftable.com/comparisons/token-yy')
                .to_return(status: 204, body: '')

    assert_equal true, Draftable.delete('token-yy')
    assert_requested request
  end

  private

  def url_side
    URI.parse('https://very.secure.file_hosting.com/file.pdf')
  end

  # once: makes a repeat request to the same offset fatal rather than replaying the
  # page for ever, so an implementation that never advances the offset fails the test
  # instead of hanging it. The trailing to_timeout is the part that does that — an
  # exhausted single-response sequence otherwise replays its last response.
  def stub_comparisons_page(offset:, results:, count:, once: false)
    stub = stub_request(:get, 'https://api.draftable.com/comparisons')
             .with(query: {limit: Draftable::Api::PAGE_LIMIT, offset: offset})
             .to_return(status: 200, body: {count: count, offset: offset, results: results}.to_json)

    once ? stub.times(1).then.to_timeout : stub
  end

  def stub_comparison(token, **attributes)
    stub_request(:get, "https://api.draftable.com/comparisons/#{token}")
      .to_return(status: 200, body: {identifier: token, creation_time: Time.now.utc.iso8601(3),
                                     public: false}.merge(attributes).to_json)
  end
end
