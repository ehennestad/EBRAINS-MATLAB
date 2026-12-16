classdef SpacesClient < ebrains.kg.api.base.BaseClient
%SpacesClient - Client for the space endpoints of the KG Core API
%   CLIENT = SpacesClient() creates a client for listing the spaces of
%   the EBRAINS Knowledge Graph (KG) that the user can read. Requests are
%   authenticated with the access token held by the EBRAINS token
%   manager.
%
%   Every method accepts Server=SERVER to select the KG server. SERVER
%   must be:
%       "prod"    - (default) The production server.
%       "preprod" - The pre-production server.
%
%   SpacesClient functions:
%       listSpaces - List the spaces the user can read
%
%   See also InstancesClient, QueriesClient, ebrains.kg.enum.KGServer

    methods
        function result = listSpaces(obj, optionalParams, serverOptions, responseOptions)
        %listSpaces - List the spaces the user can read
        %   RESULT = listSpaces(OBJ) returns one page of the KG spaces the
        %   user can read. RESULT is the data array of the response: one
        %   element per space, holding its schema.org identifier and name.
        %
        %   RESULT = listSpaces(OBJ,permissions=true) also returns the
        %   user's permissions in each space, such as "READ", "CREATE" or
        %   "RELEASE", under the key
        %   "https://core.kg.ebrains.eu/vocab/meta/permissions".
        %
        %   RESULT = listSpaces(...,Name=VALUE) also specifies one or more of
        %   the following:
        %       from=FROM             - Offset of the first result.
        %       size=SIZE             - Maximum number of results.
        %       returnTotalResults=TF - Whether to include the total count.
        %
        %   RESULT = listSpaces(...,Server=SERVER) also specifies the KG
        %   server to send the request to.
        %
        %   RESULT = listSpaces(...,RawOutput=TF) also specifies whether to
        %   return the response body as text, preserving the original JSON-LD
        %   keys and the total count, instead of the decoded data array.

            arguments
                obj (1,1) ebrains.kg.api.SpacesClient
                optionalParams.permissions            logical
                optionalParams.from                   uint64
                optionalParams.size                   uint64
                optionalParams.returnTotalResults     logical
                serverOptions.Server (1,1) ebrains.kg.enum.KGServer = "prod"
                responseOptions.RawOutput (1,1) logical = false
            end

            OPERATION = "GET";
            ENDPOINT_PATH = "/spaces";

            req = obj.initializeRequestMessage(OPERATION);

            apiURL = obj.buildApiURL(serverOptions.Server, ENDPOINT_PATH, struct, optionalParams);

            if responseOptions.RawOutput
                resp = obj.sendRequest(req, apiURL, obj.getOptionsForRawResponse());
            else
                resp = obj.sendRequest(req, apiURL);
            end

            if resp.StatusCode ~= "OK"
                obj.throwError("listSpaces", resp, serverOptions.Server)
            end

            if responseOptions.RawOutput
                result = resp.Body.Data;
            else
                result = resp.Body.Data.data;
            end
        end
    end
end
