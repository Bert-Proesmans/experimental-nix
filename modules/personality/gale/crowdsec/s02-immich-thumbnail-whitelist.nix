# Drops matching log lines before they reach the scenarios.
# WARN; Must run during the enrich stage (s02)!
#
# Test it on a line of the access log using;
# cscli explain --log '<log line>' --type nginx --verbose
#
# Find more to whitelist in the alerts using;
# cscli alerts inspect <ALERT_ID> --details
{
  name = "bertp/immich-thumbnail-whitelist";
  description = "Whitelist missing Immich thumbnails and videos";
  filter = "evt.Meta.service == 'http' && evt.Meta.log_type in ['http_access-log', 'http_error-log']";
  whitelist =
    let
      # WARN; Expressions take plain regex, the named patterns of Grok only exist in the parsers!
      uuidPattern = "[A-Fa-f0-9]{8}-(?:[A-Fa-f0-9]{4}-){3}[A-Fa-f0-9]{12}";
      # NOTE; Immich answers 400 for an asset that is deleted or no longer shared, and 404 while the thumbnail does not
      # exist yet or buddy is offline. The scenario http-probing bans a visitor after ~10 of either.
      missing = "evt.Meta.http_verb == 'GET' && evt.Meta.http_status in ['400', '404']";
    in
    {
      reason = "Missing Immich asset";
      # WARN; Keep both ends anchored. http_path includes the query, so a scanner could otherwise hide any request by adding
      # a whitelisted path to it.
      expression = [
        # eg /api/assets/3f43e1e8-8360-416e-a0cd-e3694ccb4054/thumbnail?size=thumbnail&c=nRgGE4KBmB9SqvQNn3z4yWY%3D&edited=true
        # eg /api/people/85095e95-619c-448b-9f06-ec32a4f408f2/thumbnail
        "${missing} && evt.Meta.http_path matches '^/api/(assets|people)/${uuidPattern}/thumbnail([?]|$)'"
        # eg /api/assets/85095e95-619c-448b-9f06-ec32a4f408f2/video/playback?c=XQgKBQDlmw9hx12Gqol5h49y90hI
        "${missing} && evt.Meta.http_path matches '^/api/assets/${uuidPattern}/video/playback([?]|$)'"
      ];
    };
}
