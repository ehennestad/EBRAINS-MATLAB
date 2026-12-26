classdef CollabsClient < ebrains.common.internal.HttpClient
% CollabsClient - Client for the collab endpoints of the EBRAINS Collaboratory
%
%   Each method mirrors one endpoint under /collabs of the Collaboratory
%   REST API.
%
%   The requests go to the Collaboratory server of the Environment
%   preference: wiki.ebrains.eu for "prod" (the default) and
%   wiki-int.ebrains.eu for "int". ebrains.useEnvironment sets the
%   preference for the current MATLAB session.
%
%   A request that only reads is sent again after a 429, 502, 503 or 504
%   response or a timeout, and a PUT request after a 429 or 503, at most
%   MaxRetries times (default 3; 0 turns retries off) and at most once
%   after a 504 or a timeout. The first retry waits RetryDelay seconds
%   (default 1), and each further one twice as long as the one before. A
%   POST request is sent once.
%
%   Example:
%       client = ebrains.collab.api.CollabsClient();
%       collabs = client.searchCollabs(search="dataset", limit=50);
%       client.createCollab("my-collab", "My collab")
%       client.addTeamUser("my-collab", "editor", "username")
%
%   See also ebrains.useEnvironment,
%   ebrains.common.constant.CollabApiBaseUrl

    properties (Constant, Access = protected)
        ErrorIdPrefix = "EBRAINS:Collab"
    end

    methods
        function collabs = searchCollabs(obj, optionalParams)
        % searchCollabs - List the collabs that match the search criteria
        %
        %   collabs = client.searchCollabs() returns a struct array with
        %   one element per collab.
        %
        %   collabs = client.searchCollabs(Name=Value) passes the query
        %   parameters of the endpoint. Some of them exclude the others,
        %   as documented by the API:
        %       search      - Keyword searched in titles and descriptions
        %       driveId     - Drive id of a single collab
        %       collabTitle - Title of a single collab
        %       limit       - Number of results per page
        %       offset      - Number of results to skip
        %       orderField  - "title", "createDate" or "mostLiked"
        %       order       - "asc" or "desc"
        %       favorite    - Only collabs the user marked as favorite
        %       memberOnly  - Only collabs the user is a member of
        %       roles       - "viewer", "editor" or "administrator"
        %       visibility  - "public" or "private"
        %
        %   An answer with status 200 (OK) that is text and not a list of
        %   collabs raises EBRAINS:Collab:searchCollabs:ResponseNotJSON.
        %   The Collaboratory answers every request with such a page while
        %   it is offline, and the message gives the title of the page.

            arguments
                obj (1,1) ebrains.collab.api.CollabsClient
                optionalParams.search (1,1) string
                optionalParams.driveId (1,1) string
                optionalParams.collabTitle (1,1) string
                optionalParams.limit (1,1) int32
                optionalParams.offset (1,1) int32
                optionalParams.orderField (1,1) string ...
                    {mustBeMember(optionalParams.orderField, ["title", "createDate", "mostLiked"])}
                optionalParams.order (1,1) string ...
                    {mustBeMember(optionalParams.order, ["asc", "desc"])}
                optionalParams.favorite (1,1) logical
                optionalParams.memberOnly (1,1) logical
                optionalParams.roles (1,1) string ...
                    {mustBeMember(optionalParams.roles, ["viewer", "editor", "administrator"])}
                optionalParams.visibility (1,1) string ...
                    {mustBeMember(optionalParams.visibility, ["public", "private"])}
            end

            request = obj.initializeRequestMessage("GET");
            apiUri = ebrains.common.internal.buildApiUri(...
                ebrains.common.constant.CollabApiBaseUrl(), "collabs", struct.empty, optionalParams);
            response = obj.sendRequest(request, apiUri);

            if response.StatusCode == "OK"
                collabs = response.Body.Data;

                % A JSON list of collabs is decoded to a struct array. A
                % body of another content type stays text, such as the
                % HTML page the Collaboratory sends with status 200 while
                % it is offline.
                if ischar(collabs) || isstring(collabs)
                    error(obj.ErrorIdPrefix + ":searchCollabs:ResponseNotJSON", ...
                        "%s", describeTextAnswer(collabs))
                end
            else
                obj.throwError("searchCollabs", response)
            end
        end

        function createCollab(obj, name, title, collabOptions)
        % createCollab - Create a collab
        %
        %   client.createCollab(name, title) creates a private collab with
        %   the given name and title. The name is the id of the collab in its
        %   URL and in the paths of the API. The request fails with 409
        %   (Conflict) when a collab with that name exists, and also when
        %   a collab with that title exists: a title is unique across the
        %   whole Collaboratory, not only among your own collabs (seen on
        %   the integration server, wiki-int.ebrains.eu).
        %
        %   client.createCollab(name, title, Name=Value) also sets fields
        %   of the request body:
        %       description - Description of the collab
        %       drive       - Whether the collab gets a drive
        %       chat        - Whether the collab gets a chat
        %       public      - Whether the collab is public (default false)
        %   description, drive and chat are left out of the request when
        %   they are not given, and the service decides their values. The
        %   API documents no default for drive and chat.
        %
        %   The integration server answers 403 (Forbidden) to a request
        %   for the new collab for some seconds after it is created. A
        %   request that follows createCollab directly may therefore need
        %   to be repeated. searchCollabs can leave the new collab out for
        %   longer than those seconds.
        %
        %   Creating a collab needs a token with the scope clb.wiki.write,
        %   which the device flow requests by default (see
        %   ebrains.iam.enum.Scope).

            arguments
                obj (1,1) ebrains.collab.api.CollabsClient
                name (1,1) string {mustBeNonzeroLengthText}
                title (1,1) string {mustBeNonzeroLengthText}
                collabOptions.description (1,1) string
                collabOptions.drive (1,1) logical
                collabOptions.chat (1,1) logical
                collabOptions.public (1,1) logical = false
            end

            payload = struct("name", name, "title", title);
            optionNames = string(fieldnames(collabOptions))';
            for optionName = optionNames
                payload.(optionName) = collabOptions.(optionName);
            end

            request = obj.initializeRequestMessage("POST", JSONPayload=jsonencode(payload));
            apiUri = ebrains.common.internal.buildApiUri(...
                ebrains.common.constant.CollabApiBaseUrl(), "collabs");
            response = obj.sendRequest(request, apiUri);

            if response.StatusCode ~= matlab.net.http.StatusCode.Created
                obj.throwError("createCollab", response)
            end
        end

        function addTeamUser(obj, collabId, role, username)
        % addTeamUser - Add a user to the team of a collab
        %
        %   client.addTeamUser(collabId, role, username) adds the user to
        %   the team of the collab in the given role. collabId is the name
        %   of the collab, as in the name field of the collabs that
        %   searchCollabs returns. role is "viewer", "editor" or
        %   "administrator". Use it for a user who is not in the team: a
        %   request for a user who is can be refused, as described below,
        %   which leaves the role as it was.
        %
        %   A 403 (Forbidden) has several causes:
        %       - The account sending the request is not an administrator
        %         of the collab.
        %       - The user is already in the team. The integration server,
        %         wiki-int.ebrains.eu, then answers that the access token
        %         was rejected, although the token is valid.
        %       - The collab was created moments ago (see createCollab).
        %
        %   A 404 (Not Found) means that the collab does not exist or, on
        %   the integration server, that the user does not exist. The API
        %   description gives 400 (Bad Request) for an unknown user.
        %
        %   ebrains.idm.api.TeamsClient.addTeamUser sends the same change
        %   through the Identity Management API, which also raises the
        %   role of a user who is in the team.

            arguments
                obj (1,1) ebrains.collab.api.CollabsClient
                collabId (1,1) string {mustBeNonzeroLengthText}
                role (1,1) string {mustBeMember(role, ["viewer", "editor", "administrator"])}
                username (1,1) string {mustBeNonzeroLengthText}
            end

            request = obj.initializeRequestMessage("PUT");
            apiUri = ebrains.common.internal.buildApiUri(...
                ebrains.common.constant.CollabApiBaseUrl(), ...
                ["collabs", collabId, "team", role, "users", username]);
            response = obj.sendRequestWithoutBody(request, apiUri);

            if response.StatusCode ~= matlab.net.http.StatusCode.NoContent
                obj.throwError("addTeamUser", response)
            end
        end
    end
end

function message = describeTextAnswer(bodyText)
% describeTextAnswer - Message for an answer to searchCollabs that is text
%
%   The message names the title of the page when the text is an HTML page
%   with one.

    arguments
        bodyText (1,1) string
    end

    pageTitle = extractBetween(bodyText, "<title>", "</title>");
    if isempty(pageTitle)
        answer = "text";
    else
        answer = sprintf("a page titled ""%s""", strtrim(pageTitle(1)));
    end

    message = sprintf("The Collaboratory answered with %s instead of a list of collabs. " + ...
        "See https://status.ebrains.eu/status/all for the state of the EBRAINS services.", answer);
end
