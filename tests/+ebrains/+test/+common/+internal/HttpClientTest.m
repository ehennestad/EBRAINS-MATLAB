classdef HttpClientTest < matlab.unittest.TestCase
    % HttpClientTest - Unit tests for ebrains.common.internal.HttpClient
    %
    % Uses MockHttpClient, a minimal concrete subclass, so that no token is
    % needed and no request reaches a server.

    properties
        Client ebrains.mocks.MockHttpClient
    end

    properties (Constant)
        % The warning MATLAB raises for a PUT or POST request without a body
        BodyWarningId = 'MATLAB:http:BodyExpectedFor'
    end

    methods (TestMethodSetup)
        function createMockClient(testCase)
            testCase.Client = ebrains.mocks.MockHttpClient();
        end
    end

    methods (Test)
        %% Request building
        function testRequestUsesGivenMethod(testCase)
            request = testCase.Client.buildRequest("PATCH");
            testCase.verifyEqual(char(request.Method), 'PATCH');
        end

        function testRequestWithoutPayloadHasNoBody(testCase)
            request = testCase.Client.buildRequest("GET");
            testCase.verifyEmpty(request.Body);
        end

        function testJsonPayloadIsSentVerbatim(testCase)
            % JSON-LD keys such as "@id" are not valid MATLAB field names,
            % so the payload has to reach the wire without re-encoding.
            payload = '{"@id":"x","@type":["A"]}';
            request = testCase.Client.buildJsonRequest("POST", payload);
            testCase.Client.addResponse('OK', struct());

            testCase.Client.dispatch(request, matlab.net.URI("https://example.org/instances"));

            testCase.verifyEqual(testCase.Client.getRequestPayload(1), payload);
        end

        function testRequestWithoutBodyIsSentWithTheBodyWarningOff(testCase)
            testCase.applyFixture(ebrains.test.fixtures.EnabledWarningFixture(testCase.BodyWarningId));
            request = testCase.Client.buildRequest("PUT");
            testCase.Client.addResponse('OK', struct());

            testCase.Client.dispatchWithoutBody(request, matlab.net.URI("https://example.org/items/1"));

            testCase.verifyEqual(testCase.Client.getRequest(1).BodyWarningState, "off");
            testCase.verifyEqual(warning('query', testCase.BodyWarningId).state, 'on');
        end

        function testRequestWithoutBodyRestoresTheBodyWarningAfterAnError(testCase)
            % No response is queued, so the mock transport raises an error.
            testCase.applyFixture(ebrains.test.fixtures.EnabledWarningFixture(testCase.BodyWarningId));
            request = testCase.Client.buildRequest("PUT");

            testCase.verifyError( ...
                @() testCase.Client.dispatchWithoutBody(request, matlab.net.URI("https://example.org/items/1")), ...
                'MockHttpTransport:NoMoreResponses');

            testCase.verifyEqual(warning('query', testCase.BodyWarningId).state, 'on');
        end

        function testOtherRequestsKeepTheBodyWarning(testCase)
            testCase.applyFixture(ebrains.test.fixtures.EnabledWarningFixture(testCase.BodyWarningId));
            request = testCase.Client.buildJsonRequest("PUT", '{"name":"x"}');
            testCase.Client.addResponse('OK', struct());

            testCase.Client.dispatch(request, matlab.net.URI("https://example.org/items/1"));

            testCase.verifyEqual(testCase.Client.getRequest(1).BodyWarningState, "on");
        end

        function testRequestWithoutOptionsKeepsTheHttpDefaults(testCase)
            request = testCase.Client.buildRequest("GET");
            testCase.Client.addResponse('OK', struct());

            testCase.Client.dispatch(request, matlab.net.URI("https://example.org/instances"));

            testCase.verifyEmpty(testCase.Client.getRequest(1).Options);
        end

        %% Retries
        function testRetriesAreOnByDefault(testCase)
            testCase.verifyEqual(testCase.Client.MaxRetries, 3);
            testCase.verifyEqual(testCase.Client.RetryDelay, 1);
        end

        function testGetIsSentAgainAfterServiceUnavailable(testCase)
            testCase.Client.RetryDelay = 0;
            testCase.Client.addResponse('ServiceUnavailable', 'busy');
            testCase.Client.addResponse('OK', struct());

            response = testCase.dispatchMethod("GET");

            testCase.verifyEqual(response.StatusCode, matlab.net.http.StatusCode.OK);
            testCase.verifyEqual(testCase.Client.getRequestCount(), 2);
        end

        function testReadIsRetriedAfterEachTransientStatus(testCase)
            testCase.Client.RetryDelay = 0;
            testCase.Client.MaxRetries = 4;
            for method = ["GET", "HEAD"]
                testCase.Client.reset();
                for status = ["TooManyRequests", "BadGateway", "ServiceUnavailable", "GatewayTimeout"]
                    testCase.Client.addResponse(status, '');
                end
                testCase.Client.addResponse('OK', struct());

                response = testCase.dispatchMethod(method);

                testCase.verifyEqual(response.StatusCode, matlab.net.http.StatusCode.OK, method);
                testCase.verifyEqual(testCase.Client.getRequestCount(), 5, method);
            end
        end

        function testPutAndDeleteAreRetriedAfterARefusal(testCase)
            % With 429 and 503 the server has not carried the request out.
            testCase.Client.RetryDelay = 0;
            for method = ["PUT", "DELETE"]
                for status = ["TooManyRequests", "ServiceUnavailable"]
                    testCase.Client.reset();
                    testCase.Client.addResponse(status, '');
                    testCase.Client.addResponse('OK', struct());

                    response = testCase.dispatchMethod(method);

                    label = method + " after " + status;
                    testCase.verifyEqual(response.StatusCode, matlab.net.http.StatusCode.OK, label);
                    testCase.verifyEqual(testCase.Client.getRequestCount(), 2, label);
                end
            end
        end

        function testPutAndDeleteAreSentOnceWhenTheOutcomeIsUnknown(testCase)
            % The server may have carried the request out before the
            % gateway answered 502 or 504.
            testCase.Client.RetryDelay = 0;
            for method = ["PUT", "DELETE"]
                for status = ["BadGateway", "GatewayTimeout"]
                    testCase.Client.reset();
                    testCase.Client.addResponse(status, '');
                    testCase.Client.addResponse('NotFound', '');

                    response = testCase.dispatchMethod(method);

                    label = method + " after " + status;
                    testCase.verifyEqual(char(response.StatusCode), char(status), label);
                    testCase.verifyEqual(testCase.Client.getRequestCount(), 1, label);
                end
            end
        end

        function testRetriesStopAfterMaxRetries(testCase)
            testCase.Client.RetryDelay = 0;
            testCase.Client.MaxRetries = 2;
            for i = 1:3
                testCase.Client.addResponse('BadGateway', '');
            end

            response = testCase.dispatchMethod("GET");

            testCase.verifyEqual(response.StatusCode, matlab.net.http.StatusCode.BadGateway);
            testCase.verifyEqual(testCase.Client.getRequestCount(), 3);
        end

        function testEachRetryWaitsTwiceAsLong(testCase)
            testCase.Client.RetryDelay = 0.05;
            for i = 1:4
                testCase.Client.addResponse('ServiceUnavailable', struct());
            end

            testCase.dispatchMethod("GET");

            sentTimes = cellfun(@(request) request.Timestamp, testCase.Client.RequestHistory);
            waitedSeconds = seconds(diff(sentTimes));
            % Only lower bounds, since a busy machine can wait longer
            shortestWaits = 0.9*[0.05, 0.1, 0.2];
            testCase.verifyGreaterThanOrEqual(waitedSeconds, shortestWaits);
        end

        function testGatewayTimeoutIsRetriedOnce(testCase)
            testCase.Client.RetryDelay = 0;
            for i = 1:4
                testCase.Client.addResponse('GatewayTimeout', '');
            end

            response = testCase.dispatchMethod("GET");

            testCase.verifyEqual(response.StatusCode, matlab.net.http.StatusCode.GatewayTimeout);
            testCase.verifyEqual(testCase.Client.getRequestCount(), 2);
        end

        function testGatewayTimeoutAndSendTimeoutShareOneRetry(testCase)
            % The 503 in between is retried, but allows no further timeout.
            testCase.Client.RetryDelay = 0;
            testCase.Client.addResponse('GatewayTimeout', '');
            testCase.Client.addResponse('ServiceUnavailable', '');
            testCase.Client.addError(MException('MATLAB:webservices:Timeout', 'timed out'));
            testCase.Client.addResponse('OK', struct());

            testCase.verifyError(@() testCase.dispatchMethod("GET"), 'MATLAB:webservices:Timeout');
            testCase.verifyEqual(testCase.Client.getRequestCount(), 3);
        end

        function testTimeoutIsNotRetriedWhenTheCallerAsksNotTo(testCase)
            % A caller that answers a timeout by asking for less turns off
            % the retry after a timeout, and keeps the one after a refusal.
            testCase.Client.RetryDelay = 0;
            request = testCase.Client.buildRequest("GET");
            apiUri = matlab.net.URI("https://example.org/instances");
            testCase.Client.addResponse('ServiceUnavailable', '');
            testCase.Client.addResponse('GatewayTimeout', '');
            testCase.Client.addError(MException('MATLAB:webservices:Timeout', 'timed out'));

            response = testCase.Client.dispatch(request, apiUri, RetryAfterTimeout=false);

            testCase.verifyEqual(response.StatusCode, matlab.net.http.StatusCode.GatewayTimeout);
            testCase.verifyEqual(testCase.Client.getRequestCount(), 2);
            testCase.verifyError( ...
                @() testCase.Client.dispatch(request, apiUri, RetryAfterTimeout=false), ...
                'MATLAB:webservices:Timeout');
            testCase.verifyEqual(testCase.Client.getRequestCount(), 3);
        end

        function testZeroMaxRetriesSendsOnce(testCase)
            testCase.Client.MaxRetries = 0;
            testCase.Client.addResponse('ServiceUnavailable', '');

            response = testCase.dispatchMethod("GET");

            testCase.verifyEqual(response.StatusCode, matlab.net.http.StatusCode.ServiceUnavailable);
            testCase.verifyEqual(testCase.Client.getRequestCount(), 1);
        end

        function testPostAndPatchAreSentOnce(testCase)
            % Repeating a POST can create a second resource.
            testCase.Client.RetryDelay = 0;
            for method = ["POST", "PATCH"]
                testCase.Client.reset();
                testCase.Client.addResponse('ServiceUnavailable', '');

                response = testCase.dispatchMethod(method);

                testCase.verifyEqual(response.StatusCode, matlab.net.http.StatusCode.ServiceUnavailable);
                testCase.verifyEqual(testCase.Client.getRequestCount(), 1, method);
            end
        end

        function testReadOnlyPostIsRetriedAsAGet(testCase)
            testCase.Client.RetryDelay = 0;
            for status = ["TooManyRequests", "BadGateway", "ServiceUnavailable", "GatewayTimeout"]
                testCase.Client.reset();
                testCase.Client.addResponse(status, '');
                testCase.Client.addResponse('OK', struct());

                request = testCase.Client.buildRequest("POST");
                response = testCase.Client.dispatch(request, ...
                    matlab.net.URI("https://example.org/instancesByIds"), IsReadOnly=true);

                testCase.verifyEqual(response.StatusCode, matlab.net.http.StatusCode.OK, status);
                testCase.verifyEqual(testCase.Client.getRequestCount(), 2, status);
            end
        end

        function testOtherFailureStatusIsNotRetried(testCase)
            testCase.Client.RetryDelay = 0;
            testCase.Client.addResponse('InternalServerError', '');

            response = testCase.dispatchMethod("GET");

            testCase.verifyEqual(response.StatusCode, matlab.net.http.StatusCode.InternalServerError);
            testCase.verifyEqual(testCase.Client.getRequestCount(), 1);
        end

        function testReadIsRetriedAfterATimeout(testCase)
            testCase.Client.RetryDelay = 0;
            testCase.Client.addError(MException('MATLAB:webservices:Timeout', 'timed out'));
            testCase.Client.addResponse('OK', struct());

            response = testCase.dispatchMethod("GET");

            testCase.verifyEqual(response.StatusCode, matlab.net.http.StatusCode.OK);
            testCase.verifyEqual(testCase.Client.getRequestCount(), 2);
        end

        function testRepeatedTimeoutIsRaisedAfterOneRetry(testCase)
            testCase.Client.RetryDelay = 0;
            for i = 1:4
                testCase.Client.addError(MException('MATLAB:webservices:Timeout', 'timed out'));
            end

            testCase.verifyError(@() testCase.dispatchMethod("GET"), 'MATLAB:webservices:Timeout');
            testCase.verifyEqual(testCase.Client.getRequestCount(), 2);
        end

        function testPutAndDeleteAreSentOnceWhenTheyTimeOut(testCase)
            testCase.Client.RetryDelay = 0;
            for method = ["PUT", "DELETE"]
                testCase.Client.reset();
                testCase.Client.addError(MException('MATLAB:webservices:Timeout', 'timed out'));
                testCase.Client.addResponse('OK', struct());

                testCase.verifyError(@() testCase.dispatchMethod(method), 'MATLAB:webservices:Timeout', method);
                testCase.verifyEqual(testCase.Client.getRequestCount(), 1, method);
            end
        end

        function testZeroMaxRetriesRaisesTheFirstTimeout(testCase)
            testCase.Client.MaxRetries = 0;
            testCase.Client.addError(MException('MATLAB:webservices:Timeout', 'timed out'));

            testCase.verifyError(@() testCase.dispatchMethod("GET"), 'MATLAB:webservices:Timeout');
            testCase.verifyEqual(testCase.Client.getRequestCount(), 1);
        end

        function testOtherSendErrorIsNotRetried(testCase)
            testCase.Client.RetryDelay = 0;
            testCase.Client.addError(MException('Test:SendFailed', 'failed'));
            testCase.Client.addResponse('OK', struct());

            testCase.verifyError(@() testCase.dispatchMethod("GET"), 'Test:SendFailed');
            testCase.verifyEqual(testCase.Client.getRequestCount(), 1);
        end

        %% Error reporting
        function testErrorIdHoldsPrefixOperationAndStatus(testCase)
            response = makeResponse('NotFound', 'no such thing');
            exception = testCase.Client.buildError("fetchThing", response);
            testCase.verifyEqual(exception.identifier, 'EBRAINS:Test:fetchThing:NotFound');
        end

        function testErrorMessageHoldsStatusNameAndBodyText(testCase)
            response = makeResponse('NotFound', 'no such thing');
            exception = testCase.Client.buildError("fetchThing", response);
            testCase.verifyEqual(exception.message, 'NotFound: no such thing');
        end

        function testErrorMessageWithoutBodyIsStatusName(testCase)
            response = matlab.net.http.ResponseMessage(matlab.net.http.StatusCode.NotFound);
            exception = testCase.Client.buildError("fetchThing", response);
            testCase.verifyEqual(exception.message, 'NotFound');
        end

        function testErrorMessageKeepsFormatCharacters(testCase)
            % "%" and "\" in the server's text must not be read as format
            % specifiers when the message is composed.
            serverText = '100% sure: C:\path\new';
            response = makeResponse('BadRequest', serverText);
            exception = testCase.Client.buildError("fetchThing", response);
            testCase.verifyEqual(exception.message, ['BadRequest: ', serverText]);
        end

        function testDescriptionReplacesBodyText(testCase)
            response = makeResponse('InternalServerError', 'stack trace');
            exception = testCase.Client.buildError("fetchThing", response, Description="server is down");
            testCase.verifyEqual(exception.message, 'InternalServerError: server is down');
        end

        function testThrowErrorThrowsWithIdentifier(testCase)
            response = makeResponse('Unauthorized', 'token expired');
            testCase.verifyError(@() testCase.Client.raiseError("fetchThing", response), ...
                'EBRAINS:Test:fetchThing:Unauthorized');
        end
    end

    methods (Access = private)
        function response = dispatchMethod(testCase, method)
            request = testCase.Client.buildRequest(method);
            response = testCase.Client.dispatch(request, matlab.net.URI("https://example.org/instances"));
        end
    end
end

function response = makeResponse(statusName, bodyText)
    response = matlab.net.http.ResponseMessage(...
        matlab.net.http.StatusCode(statusName), [], matlab.net.http.MessageBody(bodyText));
end
