source 'https://rubygems.org'

# The supported Ruby range lives in draftable.gemspec, so it is not repeated here.

gem 'faraday', '>= 2.0' # a nice wrapper around ruby's inbuilt Net::HTTP
gem 'faraday-multipart' # multipart file uploads, extracted from faraday in 2.0

group :development do
  gem 'rake' # the Rakefile's test task entry point
  gem 'minitest', '~> 5.8' # testing framework
  gem 'webmock', '>= 3.9.0' # for mocking http requests to Draftable API
  gem 'byebug'
end