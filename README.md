# Draftable
This gem provides an interface to the Draftable document comparison API.

The API documentation can be found here: [Draftable API](https://api.draftable.com/)

## Installation
For Rails apps just add it to your `Gemfile`
```ruby
gem 'draftable'
```
and run `bundle install`

For any other ruby application first you have to install the gem
```bash
gem install draftable
```
and then require it in your app
```ruby
require 'draftable'
```

## Usage
To use this gem you have to first configure it so that the API knows where to connect to and what credentials to use
```ruby
Draftable.configure do |config|
  config.api_key = 'xxx'
  config.account = 'your draftable account id'
  config.api_url = 'your.instance.address'
end
```

The `api_url` is optional and only required when you run a self-hosted instance of Draftable. It defaults to `https://api.draftable.com`.

### Create comparison
To compare 2 files you can pass either an instance of `URI` or an instance of `IO` like the `File` class. 

```ruby
old_file = File.open('old_file.pdf')
new_file = File.open('new_file.pdf')
token = Draftable.compare(old_file: old_file, new_file: new_file)
```
The above will create a comparison and will return the token used to fetch the comparison. 

The comparison can take a few seconds so it's better to generate a unique token and send it with your request. That way Draftable will not block the connection and you can redirect your user to the viewer and show them the loading screen.

```ruby
old_file = URI.parse('https://s3.amazon.com/bucket-name/old_file.pdf')
new_file = URI.parse('https://s3.amazon.com/bucket-name/new_file.pdf')
unique_token = SecureRandom.uuid
token = Draftable.compare(old_file: old_file, new_file: new_file, token: unique_token)
```

### Expiring a comparison

By default a comparison is kept indefinitely, and its rendered artefacts occupy storage on the
Draftable instance for as long as it exists. Pass `expires` to have Draftable delete the comparison
and its artefacts for you. It accepts a duration in seconds or an absolute `Time`, and the resulting
timestamp must be in the future.

```ruby
# Keep this comparison for 90 days
Draftable.compare(old_file: old_file, new_file: new_file, expires: 90 * 24 * 60 * 60)

# Or give an absolute time, in any zone
Draftable.compare(old_file: old_file, new_file: new_file, expires: Time.now + 3600)
```

The value is sent as an absolute UTC timestamp, which is what the API requires.

A caller that stores tokens should be ready to create the comparison again once it expires.
`Draftable.status` reports a comparison that no longer exists as `:not_found`, so that case is a
status to branch on rather than an exception to inspect. A comparison past its expiry time is
`:not_found` as well, even before Draftable has deleted it: until then the API still returns it,
but the viewer will not show it. A comparison with no expiry time is reported by its state.

```ruby
case Draftable.status(token)
when :ready     then show_comparison(token)
when :pending   then show_loading_screen
when :failed    then show_error
when :not_found then token = create_the_comparison_again
end
```

### Errors

Every failed request raises `Draftable::Error`, or `Draftable::NotFound` for a `404`. Both descend
from `StandardError`, so existing `rescue StandardError` callers are unaffected.

### Listing and deleting comparisons

```ruby
Draftable.each_comparison { |comparison| ... }  # each one in turn, a page at a time
Draftable.all                                   # every comparison, as a single array
Draftable.delete('token')                       # true, including when it has already gone
```

`Draftable.each_comparison` fetches one page at a time and yields each comparison as it goes, so the
gem holds a single page rather than the whole account. What a caller retains is its own business.
Called without a block it returns an `Enumerator`, which issues no request until it is iterated, and
re-walks from the first page if iterated again. Prefer this to `all` for housekeeping that only needs
to look at each comparison in turn.

Paging is by offset, so do not delete as the walk proceeds: each deletion moves the remainder down a
place and the walk steps over them, returning normally having seen only part of the account. Collect
the comparisons to remove and delete them once the walk has finished.

`Draftable.all` materialises every comparison into one array, so its memory use is proportional to the
number of comparisons on the account. `Draftable.delete` treats a `404` as success so that bulk
housekeeping is idempotent.

All comparisons are created as `private` by default. To view the private comparison 
```ruby
token = 'token-id'
url = Draftable.private_comparison(token, (Time.now + 60).to_i)
```

`comparison` returns the unsigned viewer URL for the same comparison. It only loads for a comparison
that is itself public, so it is of limited use while this gem always creates private ones.

```ruby
token = 'token-id'
url = Draftable.comparison(token)
```

Either will return a link that you can embed in your `iframe` or open in a new window/tab.

## Limitations
  * At the moment the gem only supports comparison of PDF files.
  * There is no way to *create* a public comparison. `public` is always sent as `false`, so
    `private_comparison` is the URL builder you want.

## License
MIT
