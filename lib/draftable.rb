# frozen_string_literal: true
require 'faraday'
require 'faraday/multipart'
require 'draftable/errors'
require 'draftable/api'
require 'draftable/configuration'

module Draftable

  class << self
    attr_accessor :configuration
  end

  def self.compare(old_file:, new_file:, token: nil, left_title: nil, right_title: nil, expires: nil)
    api.create(old_file: old_file, new_file: new_file, token: token, left_title: left_title,
               right_title: right_title, expires: expires)
  end

  def self.status(token)
    api.status(token)
  end

  def self.each_comparison(&block)
    api.each_comparison(&block)
  end

  def self.all
    api.all
  end

  def self.delete(token)
    api.delete(token)
  end

  def self.comparison(token)
    api.comparison(token)
  end

  def self.private_comparison(token, valid_until)
    api.private_comparison(token, valid_until)
  end

  protected

  def self.configuration
    @configuration ||= Configuration.new
  end

  # The Api instance captures the configuration at construction, so it has to go
  # with it or a reset leaves the old credentials in play.
  def self.reset
    @configuration = nil
    @api = nil
  end

  def self.configure
    yield(configuration)
  end

  def self.configured?
    self.configuration.valid?
  end

  private

  def self.api
    @api ||= Api.new
  end
end
