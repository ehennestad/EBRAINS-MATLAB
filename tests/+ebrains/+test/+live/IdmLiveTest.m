classdef IdmLiveTest < matlab.unittest.TestCase
    % IdmLiveTest - Live checks of ebrains.idm.listTeams
    %
    % Lists teams through the real EBRAINS Identity Management API, and
    % converts the answer to a table.
    % Tagged "LiveIntegration"; see BucketLiveTest.

    properties (Constant)
        % Collab the CI service account is an editor of. The team of a
        % collab has the name of the collab.
        TeamName = "eivihe-sandbox"
    end

    methods (Test, TestTags = {'LiveIntegration'})
        function testListTeamsFindsKnownTeam(testCase)
            teams = ebrains.idm.listTeams();

            testCase.assertClass(teams, 'table')
            testCase.assertEqual(string(teams.Properties.VariableNames), ["Name", "Title", "Description", "Id"])
            testCase.verifyClass(teams.Name, 'string')
            testCase.verifyTrue(any(teams.Name == testCase.TeamName))
        end
    end
end
