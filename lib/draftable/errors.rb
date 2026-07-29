# frozen_string_literal: true
module Draftable
  class Error < StandardError; end

  # Raised when the API reports that a comparison does not exist, which includes
  # one Draftable has already deleted at its expiry time.
  class NotFound < Error; end
end