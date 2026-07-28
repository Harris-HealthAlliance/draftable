Gem::Specification.new do |spec|
  spec.name        = 'draftable'
  spec.version     = '0.2.0'
  spec.date        = '2026-07-28'
  spec.summary     = "API interface for Draftable document comparison"
  spec.description = "This gem provides easy to use integration with Draftable document comparison API"
  spec.authors     = ["Mirek Sawicz"]
  spec.email       = 'mirek.sawicz@gmail.com'
  spec.files       = ["lib/draftable.rb", "lib/draftable/api.rb", 'lib/draftable/configuration.rb',
                      'lib/draftable/errors.rb']
  spec.license       = 'MIT'
  spec.add_development_dependency 'minitest', '>= 5.8.4'
  spec.add_development_dependency 'bundler', '>= 2.1.4'
  spec.add_development_dependency 'rake', '>= 13.0'
  spec.add_development_dependency 'webmock', '>= 3.9.0'
  spec.add_runtime_dependency 'faraday', '>= 2.0'
  spec.add_runtime_dependency 'faraday-multipart', '>= 1.0'
  spec.required_ruby_version = '>= 3.4'
end
